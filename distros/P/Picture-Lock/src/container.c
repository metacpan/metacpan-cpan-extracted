#include "piclock/config.h"
#include "piclock/container.h"

#include <errno.h>
#include <string.h>

#include "piclock/piclock.h"
#include "piclock/blake2b.h"
#include "piclock/image.h"
#include "piclock/portable.h"
#include "piclock/stream.h"
#include "piclock/wipe.h"

/* A directory into a locked file and back. container.h says what is
 * promised, and the contract of Phase 12 has every step by its name. */

static piclock_container_hook hook_asked = NULL;
static void *hook_ctx = NULL;

void piclock_container_set_hook(piclock_container_hook hook, void *ctx)
{
    hook_asked = hook;
    hook_ctx   = ctx;
}

/* ---- the name one file keeps ------------------------------------------------ */

/* What parts a path from the name at its end. */
static int parts_a_path(char c)
{
#if defined(_WIN32)
    return c == '/' || c == '\\' || c == ':';
#else
    return c == '/';
#endif
}

int piclock_name_fits(const uint8_t *name, size_t len)
{
    size_t i;

    if (!name || len < 1 || len > PICLOCK_NAME_MAX)
        return 0;
    if (name[0] == '.' && (len == 1 || (len == 2 && name[1] == '.')))
        return 0;
    for (i = 0; i < len; i++)
        if (name[i] == 0 || name[i] == '/')
            return 0;
    return 1;
}

const char *piclock_name_of(const char *path, size_t *len)
{
    size_t all = strlen(path), start = all;

    while (start > 0 && !parts_a_path(path[start - 1]))
        start--;
    *len = all - start;
    return path + start;
}

/* before bytes of a path, a / where one is asked for, and a name. */
static char *path_made(const char *path, size_t before, int slash, const uint8_t *name, size_t len)
{
    char *made = (char *)piclock_malloc(before + (slash ? 1 : 0) + len + 1);
    size_t at = before;

    if (!made)
        return NULL;
    if (before)
        memcpy(made, path, before);
    if (slash)
        made[at++] = '/';
    if (len)
        memcpy(made + at, name, len);
    made[at + len] = '\0';
    return made;
}

char *piclock_path_under(const char *directory, const uint8_t *name, size_t len)
{
    size_t before = strlen(directory);

    return path_made(directory, before, before && !parts_a_path(directory[before - 1]), name, len);
}

char *piclock_path_beside(const char *file, const uint8_t *name, size_t len)
{
    size_t last = 0;

    (void)piclock_name_of(file, &last);
    return path_made(file, strlen(file) - last, 0, name, len);
}

#if defined(_WIN32) || (defined(PICLOCK_HAVE_OPENAT) && defined(PICLOCK_HAVE_UTIMENSAT))

/* On Windows every call below that is the system's is windows.h's, which
 * has each as that system has it. Nothing else in this file knows. */
#if defined(_WIN32)
#define PICLOCK_WINDOWS_AS_POSIX 1
#include "piclock/windows.h"
#else
#include <sys/types.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#endif

#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif

#define PIECE 65536

#if defined(PICLOCK_HAVE_ST_MTIM)
#define NANOSECONDS(st) ((st).st_mtim.tv_nsec)
#elif defined(PICLOCK_HAVE_ST_MTIMESPEC)
#define NANOSECONDS(st) ((st).st_mtimespec.tv_nsec)
#elif defined(PICLOCK_HAVE_ST_MTIMENSEC)
#define NANOSECONDS(st) ((st).st_mtimensec)
#else
#define NANOSECONDS(st) 0
#endif

/* The part of a second of when a file was last changed, as the walk of a
 * directory has it: nothing, where the system says what is no part of a
 * second. */
static uint32_t nanoseconds_of(const struct stat *st)
{
    long n = (long)NANOSECONDS(*st);

    return n < 0 || n > 999999999 ? 0 : (uint32_t)n;
}

int piclock_container_supported(void)
{
    return 1;
}

/* A step is about to be made. 0, or -1 with errno, as the system call it
 * stands before would answer: a test may refuse it. */
static int step(int which)
{
    int refused = hook_asked ? hook_asked(hook_ctx, which) : 0;

    if (refused) {
        errno = refused;
        return -1;
    }
    return 0;
}

static char *joined(const char *path, const char *more)
{
    size_t a = strlen(path), b = strlen(more);
    char *both = (char *)piclock_malloc(a + b + 1);

    if (both) {
        memcpy(both, path, a);
        memcpy(both + a, more, b + 1);
    }
    return both;
}

/* Whether a name is taken, by anything at all. A link counts as itself. */
static int there(const char *path)
{
    struct stat st;

    return lstat(path, &st) == 0;
}

static int write_all(int fd, const uint8_t *bytes, size_t len)
{
    ssize_t put;

    if (step(PICLOCK_STEP_WRITE) != 0)
        return -1;
    while (len) {
        put = write(fd, bytes, len);
        if (put < 0 && errno == EINTR)
            continue;
        if (put < 0)
            return -1;
        bytes += put;
        len   -= (size_t)put;
    }
    return 0;
}

static int write_at(int fd, const uint8_t *bytes, size_t len, off_t at)
{
    ssize_t put;

    while (len) {
        put = pwrite(fd, bytes, len, at);
        if (put < 0 && errno == EINTR)
            continue;
        if (put < 0)
            return -1;
        bytes += put;
        len   -= (size_t)put;
        at    += put;
    }
    return 0;
}

/* As many bytes as were asked for, or as many as there are. */
static int read_all(int fd, uint8_t *bytes, size_t want, size_t *got)
{
    ssize_t had;

    *got = 0;
    while (*got < want) {
        had = read(fd, bytes + *got, want - *got);
        if (had < 0 && errno == EINTR)
            continue;
        if (had < 0)
            return -1;
        if (had == 0)
            break;
        *got += (size_t)had;
    }
    return 0;
}

/* To the disk, as far as this system can be made to go. */
static int flushed(int fd)
{
#ifdef F_FULLFSYNC
    if (fcntl(fd, F_FULLFSYNC) == 0)
        return 0;
#endif
    return fsync(fd);
}

/* The directory a name is in, as a path of its own. It is worked out before
 * anything is made, so that there is no memory to ask for once a name has
 * been given. */
static char *directory_of(const char *path)
{
    size_t n = strlen(path);
    char *dir = (char *)piclock_malloc(n + 2);

    if (!dir)
        return NULL;
    memcpy(dir, path, n + 1);
    while (n > 0 && dir[n - 1] != '/')
        n--;
    if (n == 0) {
        dir[0] = '.';
        dir[1] = '\0';
    } else {
        dir[n > 1 ? n - 1 : 1] = '\0';
    }
    return dir;
}

/* A directory is flushed, so that a name given in it outlasts a power cut.
 * A system that will not flush a directory says EINVAL, and that is let
 * pass. */
static int directory_flushed(const char *dir)
{
    int fd, code, why;

    fd = open(dir, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
        return -1;
    code = fsync(fd);
    why  = errno;
    close(fd);
    if (code != 0 && why == EINVAL)
        return 0;
    errno = why;
    return code;
}

/* A plain file, opened. Not to wait should a pipe have the name, and what
 * was opened is then asked what it is. */
static int plain_opened(const char *path, int flags, struct stat *st)
{
    int fd = open(path, flags | O_NONBLOCK | O_CLOEXEC), why;

    if (fd < 0)
        return -1;
    if (fstat(fd, st) != 0) {
        why = errno;
        close(fd);
        errno = why;
        return -1;
    }
    if (!S_ISREG(st->st_mode)) {
        close(fd);
        errno = S_ISDIR(st->st_mode) ? EISDIR : EINVAL;
        return -1;
    }
    return fd;
}

/* The last 32 bytes that came by. Of a tree that is whole, they are its
 * digest. */
typedef struct {
    uint8_t last[PICLOCK_TREE_DIGEST];
    size_t  have;
} tail;

static void tail_take(tail *t, const uint8_t *bytes, size_t len)
{
    size_t keep;

    if (len >= sizeof t->last) {
        memcpy(t->last, bytes + len - sizeof t->last, sizeof t->last);
        t->have = sizeof t->last;
        return;
    }
    keep = t->have < sizeof t->last - len ? t->have : sizeof t->last - len;
    memmove(t->last, t->last + t->have - keep, keep);
    memcpy(t->last + keep, bytes, len);
    t->have = keep + len;
}

static int in_the_chunks(int code)
{
    return code == PICLOCK_E_DAMAGED || code == PICLOCK_E_STREAM || code == PICLOCK_E_ARCHIVE;
}

/* ---- reading a locked file -------------------------------------------------- */

/* A locked file opened and its header opened, which costs the derivation.
 * The file is left where its chunks begin, with the key that opens them. */
static int file_opened(const char *path, const piclock_secret *secret, uint32_t longer,
                       const piclock_limits *limits, int *fd_out, uint8_t *ks, uint8_t *prefix,
                       piclock_report *report)
{
    uint8_t header[PICLOCK_HEADER_BYTES], master[PICLOCK_KEY_BYTES];
    struct stat st;
    size_t got = 0;
    int fd, code, why;

    fd = plain_opened(path, O_RDONLY, &st);
    if (fd < 0 || read_all(fd, header, sizeof header, &got) != 0) {
        why = errno;
        if (fd >= 0)
            close(fd);
        errno = why;
        report->at = PICLOCK_AT_FILE;
        return PICLOCK_E_FILE;
    }
    report->length = (uint64_t)st.st_size;
    code = piclock_header_open(header, got, secret, longer, limits, master, prefix);
    if (code != PICLOCK_OK) {
        close(fd);
        return code;
    }
    piclock_stream_key(master, ks);
    piclock_wipe(master, sizeof master);
    *fd_out = fd;
    return PICLOCK_OK;
}

/* The chunks of a file that stands where they begin, opened one after
 * another, and what they hold handed on. */
static int chunks_read(int fd, const uint8_t *ks, const uint8_t *prefix,
                       piclock_stream_sink sink, void *ctx, piclock_report *report)
{
    piclock_stream_reader reader;
    uint8_t *piece = (uint8_t *)piclock_malloc(PIECE);
    size_t got = 0;
    int code, why = 0, lost = 0;

    if (!piece)
        return PICLOCK_E_MEMORY;
    code = piclock_stream_reader_begin(&reader, ks, prefix, sink, ctx);
    while (code == PICLOCK_OK) {
        if (read_all(fd, piece, PIECE, &got) != 0) {
            why  = errno;
            lost = 1;
            report->at = PICLOCK_AT_FILE;
            code = PICLOCK_E_FILE;
            break;
        }
        if (!got)
            break;
        code = piclock_stream_reader_feed(&reader, piece, got);
    }
    if (code == PICLOCK_OK)
        code = piclock_stream_reader_end(&reader);
    if (!lost)
        why = errno;
    report->chunk = piclock_stream_reader_chunk(&reader);
    piclock_stream_reader_free(&reader);
    piclock_wipe(piece, PIECE);
    piclock_free(piece);
    errno = why;
    return code;
}

typedef struct {
    piclock_tree_parser *parser;
    tail                 end;
} parser_in;

static int to_parser(void *ctx, const uint8_t *bytes, size_t len)
{
    parser_in *in = (parser_in *)ctx;

    tail_take(&in->end, bytes, len);
    return piclock_tree_parser_feed(in->parser, bytes, len);
}

/* A locked file read whole: its header, every chunk, and the tree to its
 * end. Nothing is written anywhere. */
static int read_whole(const char *path, const piclock_secret *secret, uint32_t longer,
                      const piclock_limits *limits, const piclock_tree_events *events, void *ctx,
                      piclock_report *report)
{
    piclock_tree_parser parser;
    parser_in in;
    uint8_t ks[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    int fd = -1, code, why;

    code = file_opened(path, secret, longer, limits, &fd, ks, prefix, report);
    if (code != PICLOCK_OK)
        return code;
    memset(&in, 0, sizeof in);
    in.parser = &parser;
    code = piclock_tree_parser_begin(&parser, events, ctx);
    if (code == PICLOCK_OK)
        code = chunks_read(fd, ks, prefix, to_parser, &in, report);
    if (code == PICLOCK_OK)
        code = piclock_tree_parser_end(&parser, &report->records, &report->bytes);
    why = errno;
    if (code == PICLOCK_OK)
        memcpy(report->digest, in.end.last, sizeof report->digest);
    report->in_chunks = in_the_chunks(code);
    piclock_tree_parser_free(&parser);
    piclock_wipe(ks, sizeof ks);
    close(fd);
    errno = why;
    return code;
}

int piclock_verify(const char *from, const piclock_secret *secret, uint32_t longer,
                   const piclock_limits *limits, const piclock_tree_events *events,
                   void *ctx, piclock_report *report)
{
    piclock_report none;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if (!from || !secret)
        return PICLOCK_E_ARGUMENT;
    return read_whole(from, secret, longer, limits, events, ctx, report);
}

int piclock_info(const char *from, const piclock_limits *limits,
                 piclock_header_info *info, uint64_t *length)
{
    uint8_t header[PICLOCK_HEADER_BYTES];
    struct stat st;
    size_t got = 0;
    int fd, why;

    if (!from || !info)
        return PICLOCK_E_ARGUMENT;
    fd = plain_opened(from, O_RDONLY, &st);
    if (fd < 0 || read_all(fd, header, sizeof header, &got) != 0) {
        why = errno;
        if (fd >= 0)
            close(fd);
        errno = why;
        return PICLOCK_E_FILE;
    }
    close(fd);
    if (length)
        *length = (uint64_t)st.st_size;
    return piclock_header_read(header, got, limits, info);
}

/* ---- taking the source away ------------------------------------------------- */

/* The directory that was locked, walked by what the locked file holds. A
 * thing is removed only if it is, now, what the file has for it. */
typedef struct {
    const piclock_lock_options *options;
    piclock_report *report;
    const char     *root;
    int             fds[PICLOCK_TREE_DEPTH_MAX + 1];
    uint32_t        modes[PICLOCK_TREE_DEPTH_MAX + 1];
    char          (*names)[PICLOCK_TREE_NAME_MAX + 1];
    int             depth;
    int             file, same;
    char            name[PICLOCK_TREE_NAME_MAX + 1];
    uint8_t        *path;
    size_t          path_len;
    uint8_t        *held;
} taker;

static void taker_told(taker *t, int kind, const uint8_t *path, size_t len, int why)
{
    t->report->kept++;
    if (t->options && t->options->note)
        t->options->note(t->options->note_ctx, kind, path, len, why);
}

/* The deepest directory that is open has had everything the locked file
 * holds in it dealt with. It is removed if it is now empty, and otherwise
 * given back the mode it had. */
static void taker_level_done(taker *t)
{
    size_t len = 0, part;
    int i, fd = t->fds[t->depth];

    if (fd >= 0 && t->depth > 0) {
        if (step(PICLOCK_STEP_REMOVE) == 0
            && unlinkat(t->fds[t->depth - 1], t->names[t->depth], AT_REMOVEDIR) == 0) {
            t->report->removed++;
        } else {
            int why = errno;

            for (i = 1; i <= t->depth; i++) {
                part = strlen(t->names[i]);
                if (i > 1)
                    t->path[len++] = '/';
                memcpy(t->path + len, t->names[i], part);
                len += part;
            }
            (void)fchmod(fd, (mode_t)t->modes[t->depth]);
            taker_told(t, PICLOCK_NOTE_KEPT_HOLDING, t->path, len, why);
        }
    }
    if (fd >= 0 && t->depth > 0)
        close(fd);
    if (t->depth > 0) {
        t->fds[t->depth] = -1;
        t->depth--;
    }
}

static int taker_entry(void *ctx, const piclock_tree_entry *e)
{
    taker *t = (taker *)ctx;
    struct stat st;
    size_t i, start = 0;
    ssize_t got;
    int parts = 1, parent, fd;

    if (!e->path_len) {
        t->fds[0] = open(t->root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        t->modes[0] = e->mode;
        if (t->fds[0] >= 0)
            (void)fchmod(t->fds[0], (mode_t)(e->mode | 0700));
        return PICLOCK_OK;
    }
    for (i = 0; i < e->path_len; i++)
        if (e->path[i] == '/') {
            parts++;
            start = i + 1;
        }
    while (t->depth > parts - 1)
        taker_level_done(t);
    memcpy(t->path, e->path, e->path_len);
    t->path_len = e->path_len;
    memcpy(t->name, e->path + start, e->path_len - start);
    t->name[e->path_len - start] = '\0';
    parent = t->fds[t->depth];

    if (e->type == PICLOCK_TREE_DIRECTORY) {
        fd = parent < 0 ? -1 : openat(parent, t->name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0 && parent >= 0)
            taker_told(t, PICLOCK_NOTE_KEPT_CHANGED, t->path, t->path_len, errno);
        if (fd >= 0)
            (void)fchmod(fd, (mode_t)(e->mode | 0700));
        t->depth++;
        t->fds[t->depth]   = fd;
        t->modes[t->depth] = e->mode;
        memcpy(t->names[t->depth], t->name, sizeof t->name);
        return PICLOCK_OK;
    }
    if (parent < 0)
        return PICLOCK_OK;
    if (e->type == PICLOCK_TREE_FILE) {
        t->file = openat(parent, t->name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        t->same = t->file >= 0 && fstat(t->file, &st) == 0 && S_ISREG(st.st_mode)
               && (uint64_t)st.st_size == e->size;
        return PICLOCK_OK;
    }
    got = readlinkat(parent, t->name, (char *)t->held, PIECE);
    if (got >= 0 && (size_t)got == e->target_len && memcmp(t->held, e->target, e->target_len) == 0
        && step(PICLOCK_STEP_REMOVE) == 0 && unlinkat(parent, t->name, 0) == 0)
        t->report->removed++;
    else
        taker_told(t, PICLOCK_NOTE_KEPT_CHANGED, t->path, t->path_len, 0);
    return PICLOCK_OK;
}

static int taker_data(void *ctx, const uint8_t *bytes, size_t len)
{
    taker *t = (taker *)ctx;
    size_t got = 0, take;

    while (t->same && len) {
        take = len < PIECE ? len : PIECE;
        if (read_all(t->file, t->held, take, &got) != 0 || got != take || memcmp(t->held, bytes, take) != 0)
            t->same = 0;
        bytes += take;
        len   -= take;
    }
    return PICLOCK_OK;
}

/* Every byte the locked file has for it has been held against the file on
 * the disk. If they were the same, and it ends there, and the name is
 * still that file, the name is removed. */
static int taker_file_done(void *ctx)
{
    taker *t = (taker *)ctx;
    struct stat open_one, named;
    size_t got = 0;
    int parent = t->fds[t->depth];

    if (parent < 0)
        return PICLOCK_OK;
    if (t->same && (read_all(t->file, t->held, 1, &got) != 0 || got != 0))
        t->same = 0;
    if (t->same && (fstat(t->file, &open_one) != 0
                    || fstatat(parent, t->name, &named, AT_SYMLINK_NOFOLLOW) != 0
                    || open_one.st_dev != named.st_dev || open_one.st_ino != named.st_ino))
        t->same = 0;
    if (t->file >= 0)
        close(t->file);
    t->file = -1;
    if (t->same && step(PICLOCK_STEP_REMOVE) == 0 && unlinkat(parent, t->name, 0) == 0)
        t->report->removed++;
    else
        taker_told(t, PICLOCK_NOTE_KEPT_CHANGED, t->path, t->path_len, 0);
    t->same = 0;
    return PICLOCK_OK;
}

static const piclock_tree_events taker_events = { taker_entry, taker_data, taker_file_done };

/* The locked file, which has its name and has been read back, is read once
 * more, and the source is taken away by what it holds. */
static void source_taken(const char *directory, const char *to, const uint8_t *master,
                         const uint8_t *prefix, const piclock_lock_options *options,
                         piclock_report *report, off_t chunks_at)
{
    piclock_tree_parser parser;
    piclock_report reading;
    parser_in in;
    taker *t = (taker *)piclock_malloc(sizeof *t);
    struct stat st;
    uint8_t ks[PICLOCK_KEY_BYTES];
    int fd = -1, code = PICLOCK_E_MEMORY, i;

    if (!t)
        return;
    memset(t, 0, sizeof *t);
    memset(&reading, 0, sizeof reading);
    memset(&in, 0, sizeof in);
    t->options = options;
    t->report  = report;
    t->root    = directory;
    t->file    = -1;
    for (i = 0; i <= PICLOCK_TREE_DEPTH_MAX; i++)
        t->fds[i] = -1;
    t->names = (char (*)[PICLOCK_TREE_NAME_MAX + 1])piclock_malloc((PICLOCK_TREE_DEPTH_MAX + 1) * sizeof *t->names);
    t->path  = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX + 1);
    t->held  = (uint8_t *)piclock_malloc(PIECE);
    piclock_stream_key(master, ks);
    in.parser = &parser;
    if (t->names && t->path && t->held)
        fd = plain_opened(to, O_RDONLY, &st);
    if (fd >= 0 && lseek(fd, chunks_at, SEEK_SET) == chunks_at)
        code = piclock_tree_parser_begin(&parser, &taker_events, t);
    if (code == PICLOCK_OK) {
        code = chunks_read(fd, ks, prefix, to_parser, &in, &reading);
        if (code == PICLOCK_OK)
            code = piclock_tree_parser_end(&parser, NULL, NULL);
        piclock_tree_parser_free(&parser);
    }
    /* Whatever is still open is closed, the deepest first, and the directory
     * itself goes last, if the whole of the file was read and it is empty. */
    if (t->file >= 0)
        close(t->file);
    while (t->depth > 0)
        taker_level_done(t);
    if (t->fds[0] >= 0) {
        if (code == PICLOCK_OK && step(PICLOCK_STEP_REMOVE) == 0 && rmdir(directory) == 0) {
            report->removed++;
        } else {
            (void)fchmod(t->fds[0], (mode_t)t->modes[0]);
            taker_told(t, PICLOCK_NOTE_KEPT_HOLDING, t->path, 0, errno);
        }
        close(t->fds[0]);
    } else if (t->path) {
        /* It was never opened, so nothing in it was looked at. */
        taker_told(t, PICLOCK_NOTE_KEPT_CHANGED, t->path, 0, 0);
    }
    if (fd >= 0)
        close(fd);
    piclock_wipe(ks, sizeof ks);
    if (t->names)
        piclock_free(t->names);
    if (t->path)
        piclock_free(t->path);
    if (t->held) {
        piclock_wipe(t->held, PIECE);
        piclock_free(t->held);
    }
    piclock_free(t);
}

/* ---- lock ------------------------------------------------------------------- */

typedef struct {
    int fd, failed, why;
} file_out;

static int to_file(void *ctx, const uint8_t *bytes, size_t len)
{
    file_out *out = (file_out *)ctx;

    if (write_all(out->fd, bytes, len) != 0) {
        out->failed = 1;
        out->why    = errno;
        return PICLOCK_E_FILE;
    }
    return PICLOCK_OK;
}

typedef struct {
    piclock_stream_writer *writer;
    tail                   end;
} sealer_in;

static int to_sealer(void *ctx, const uint8_t *bytes, size_t len)
{
    sealer_in *in = (sealer_in *)ctx;

    tail_take(&in->end, bytes, len);
    return piclock_stream_writer_feed(in->writer, bytes, len);
}

/* In the walk that writes, the caller is told only what is new since the
 * walk that looked: the file that is left out, and whatever has appeared
 * that cannot be kept. A file of two names was told of by the first. */
static void second_note(void *ctx, int kind, const uint8_t *path, size_t len, int why)
{
    const piclock_lock_options *options = (const piclock_lock_options *)ctx;

    if (options && options->note && kind != PICLOCK_NOTE_MANY_NAMES)
        options->note(options->note_ctx, kind, path, len, why);
}

/* A file is given its name, and the name it was made under is taken away.
 * A link cannot write over a name that has been taken meanwhile. Where the
 * disk has no links the name is looked for and the file moved. */
static int named_as(const char *partial, const char *to)
{
    if (link(partial, to) == 0) {
        (void)unlink(partial);
        return 0;
    }
    if (errno == EEXIST)
        return -1;
    if (there(to)) {
        errno = EEXIST;
        return -1;
    }
    return rename(partial, to);
}

int piclock_lock(const char *directory, const char *to, const piclock_secret *secret,
                 uint32_t radius, uint32_t width, uint32_t height,
                 const piclock_cost *cost, const piclock_limits *limits,
                 const piclock_lock_options *options, piclock_report *report)
{
    piclock_report none, back;
    piclock_tree_options first, second;
    piclock_tree_totals totals;
    piclock_header_info info;
    piclock_stream_writer writer;
    sealer_in in;
    file_out out;
    struct stat st;
    uint8_t header[PICLOCK_HEADER_BYTES], master[PICLOCK_KEY_BYTES], ks[PICLOCK_KEY_BYTES];
    char *partial, *beside;
    int fd = -1, made = 0, named = 0, code = PICLOCK_OK, why = 0;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if (!directory || !to || !secret || !cost)
        return PICLOCK_E_ARGUMENT;
    partial = joined(to, ".partial");
    beside  = directory_of(to);
    if (!partial || !beside) {
        if (partial)
            piclock_free(partial);
        if (beside)
            piclock_free(beside);
        return PICLOCK_E_MEMORY;
    }
    memset(&totals, 0, sizeof totals);
    memset(&first, 0, sizeof first);
    memset(&second, 0, sizeof second);
    memset(&in, 0, sizeof in);
    memset(&out, 0, sizeof out);
    memset(&back, 0, sizeof back);
    if (options) {
        first.note     = options->note;
        first.note_ctx = options->note_ctx;
    }
    second.note     = second_note;
    second.note_ctx = (void *)options;

    /* K1: neither name is taken. */
    if (there(to)) {
        report->at = PICLOCK_AT_TARGET;
        code = PICLOCK_E_EXISTS;
    } else if (there(partial)) {
        report->at = PICLOCK_AT_PARTIAL;
        code = PICLOCK_E_EXISTS;
    }
    /* K2: a header for this file and no other. */
    if (code == PICLOCK_OK)
        code = piclock_header_make(secret, radius, width, height, cost, limits, header, master);
    if (code == PICLOCK_OK)
        code = piclock_header_read(header, sizeof header, limits, &info);
    /* K3: what cannot be kept is told before anything is made. */
    if (code == PICLOCK_OK) {
        code = piclock_tree_check(directory, &first, &totals);
        why  = errno;
        if (code == PICLOCK_E_FILE)
            report->at = PICLOCK_AT_SOURCE;
    }
    /* K4 */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_MAKE) == 0)
            fd = open(partial, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0 || fstat(fd, &st) != 0) {
            why  = errno;
            code = fd < 0 && why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        }
        made = fd >= 0;
    }
    /* K5: the header, and the tree sealed as it is walked. */
    if (code == PICLOCK_OK && write_all(fd, header, sizeof header) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (code == PICLOCK_OK) {
        second.leave_out    = 1;
        second.leave_device = (uint64_t)st.st_dev;
        second.leave_inode  = (uint64_t)st.st_ino;
        out.fd    = fd;
        in.writer = &writer;
        piclock_stream_key(master, ks);
        code = piclock_stream_writer_begin(&writer, ks, info.prefix, to_file, &out);
        if (code == PICLOCK_OK)
            code = piclock_tree_write(directory, &second, to_sealer, &in, &totals);
        if (code == PICLOCK_OK)
            code = piclock_stream_writer_end(&writer);
        why = out.failed ? out.why : errno;
        piclock_stream_writer_free(&writer);
        piclock_wipe(ks, sizeof ks);
        if (code == PICLOCK_E_FILE)
            report->at = out.failed ? PICLOCK_AT_PARTIAL : PICLOCK_AT_SOURCE;
    }
    /* K6 */
    if (code == PICLOCK_OK && (step(PICLOCK_STEP_SYNC) != 0 || flushed(fd) != 0)) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (fd >= 0 && close(fd) != 0 && code == PICLOCK_OK) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    /* K7: opened again by its name and read back whole, with the same
     * secret. It must hold the tree that was just written. */
    if (code == PICLOCK_OK && step(PICLOCK_STEP_CHECK) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (code == PICLOCK_OK) {
        report->inner = read_whole(partial, secret, width > height ? width : height, limits,
                                   NULL, NULL, &back);
        why = errno;
        if (report->inner != PICLOCK_OK || back.records != totals.records
            || back.bytes != totals.bytes || in.end.have != sizeof in.end.last
            || memcmp(back.digest, in.end.last, sizeof in.end.last) != 0) {
            report->chunk     = back.chunk;
            report->in_chunks = back.in_chunks;
            /* No memory to read it back with is not a file that reads back
             * wrong. */
            code = report->inner == PICLOCK_E_MEMORY ? PICLOCK_E_MEMORY : PICLOCK_E_VERIFY;
        }
    }
    /* K8 */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_PUBLISH) != 0 || named_as(partial, to) != 0) {
            why  = errno;
            code = why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else {
            named = 1;
            report->records = back.records;
            report->bytes   = back.bytes;
            report->length  = back.length;
            memcpy(report->digest, back.digest, sizeof report->digest);
            if (directory_flushed(beside) != 0) {
                why  = errno;
                code = PICLOCK_E_FILE;
                report->at = PICLOCK_AT_TARGET;
            }
        }
    }
    /* K9 */
    if (code == PICLOCK_OK && options && options->remove)
        source_taken(directory, to, master, info.prefix, options, report, PICLOCK_HEADER_BYTES);

    if (made && !named)
        (void)unlink(partial);
    piclock_wipe(master, sizeof master);
    piclock_wipe(header, sizeof header);
    piclock_free(partial);
    piclock_free(beside);
    errno = why;
    return code;
}

/* ---- unlock ----------------------------------------------------------------- */

/* Takes away a directory this file made, and all that is in it, by its
 * handles and through no link. What will not go is left: a failure here is
 * not told over the one that led to it. */
static void swept(int parent, const char *name, int depth)
{
    struct stat st;
    struct dirent *entry;
    DIR *dir = NULL;
    int fd, pass, more;

    if (fstatat(parent, name, &st, AT_SYMLINK_NOFOLLOW) != 0)
        return;
    if (!S_ISDIR(st.st_mode)) {
        (void)unlinkat(parent, name, 0);
        return;
    }
    if (depth > PICLOCK_TREE_DEPTH_MAX + 1)
        return;
    /* Its mode may keep its owner out. If it cannot be changed, what follows
     * fails by itself and the directory is left. */
    if (fchmodat(parent, name, 0700, 0) != 0)
        errno = 0;
    fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd >= 0)
        dir = fdopendir(fd);
    if (dir) {
        for (pass = 0, more = 1; more && pass < 8; pass++) {
            more = 0;
            rewinddir(dir);
            while ((entry = readdir(dir)) != NULL) {
                if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, ".."))
                    continue;
                swept(fd, entry->d_name, depth + 1);
                more = 1;
            }
        }
        closedir(dir);
    } else if (fd >= 0) {
        close(fd);
    }
    (void)unlinkat(parent, name, AT_REMOVEDIR);
}

typedef struct {
    piclock_tree_extractor *x;
    piclock_tree_note       note;
    void                   *note_ctx;
    int                     failed, why;
} filler;

static int to_filler(void *ctx, const uint8_t *bytes, size_t len)
{
    filler *f = (filler *)ctx;
    int code;

    if (step(PICLOCK_STEP_PIECE) != 0) {
        f->failed = 1;
        f->why    = errno;
        return PICLOCK_E_FILE;
    }
    code = piclock_tree_extract_feed(f->x, bytes, len);
    if (code == PICLOCK_E_FILE) {
        f->failed = 1;
        f->why    = errno;
    }
    if (code == PICLOCK_E_COLLISION && f->note && f->x->where)
        f->note(f->note_ctx, PICLOCK_NOTE_COLLIDED, f->x->where, f->x->where_len, EEXIST);
    if ((code == PICLOCK_E_NAME || code == PICLOCK_E_LINK) && f->note && f->x->where)
        f->note(f->note_ctx, code == PICLOCK_E_NAME ? PICLOCK_NOTE_UNHELD : PICLOCK_NOTE_UNLINKED,
                f->x->where, f->x->where_len, 0);
    return code;
}

int piclock_unlock(const char *from, const char *to, const piclock_secret *secret,
                   uint32_t longer, const piclock_limits *limits,
                   piclock_tree_note note, void *note_ctx, piclock_report *report)
{
    piclock_report none;
    piclock_tree_extractor *x;
    filler f;
    uint8_t ks[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    char *partial;
    int fd = -1, made = 0, named = 0, begun = 0, opened = 0, code = PICLOCK_OK, why = 0;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if (!from || !to || !secret)
        return PICLOCK_E_ARGUMENT;
    partial = joined(to, ".partial");
    x = (piclock_tree_extractor *)piclock_malloc(sizeof *x);
    if (!partial || !x) {
        if (partial)
            piclock_free(partial);
        if (x)
            piclock_free(x);
        return PICLOCK_E_MEMORY;
    }
    memset(&f, 0, sizeof f);
    f.x        = x;
    f.note     = note;
    f.note_ctx = note_ctx;

    /* U1 */
    if (there(to)) {
        report->at = PICLOCK_AT_TARGET;
        code = PICLOCK_E_EXISTS;
    } else if (there(partial)) {
        report->at = PICLOCK_AT_PARTIAL;
        code = PICLOCK_E_EXISTS;
    }
    /* U2: a wrong secret stops here, with nothing made. */
    if (code == PICLOCK_OK) {
        code = file_opened(from, secret, longer, limits, &fd, ks, prefix, report);
        why  = errno;
        opened = code == PICLOCK_OK;
    }
    /* U3 */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_MAKE) != 0 || mkdir(partial, 0700) != 0) {
            why  = errno;
            code = why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        } else {
            made = 1;
        }
    }
    /* U4: filled as the chunks prove sound. */
    if (code == PICLOCK_OK) {
        code = piclock_tree_extract_begin(x, partial);
        why  = errno;
        begun = code == PICLOCK_OK;
        if (begun)
            piclock_tree_extract_tell(x, note, note_ctx);
        if (code == PICLOCK_E_FILE)
            report->at = PICLOCK_AT_PARTIAL;
    }
    if (code == PICLOCK_OK) {
        code = chunks_read(fd, ks, prefix, to_filler, &f, report);
        why  = f.failed ? f.why : errno;
        if (code == PICLOCK_E_FILE && f.failed)
            report->at = PICLOCK_AT_PARTIAL;
    }
    if (code == PICLOCK_OK) {
        code = piclock_tree_extract_end(x, &report->records, &report->bytes);
        why  = errno;
        report->times = x->times;
        if (code == PICLOCK_E_FILE)
            report->at = PICLOCK_AT_PARTIAL;
    }
    /* Damage is in the chunks only once the header has opened. */
    report->in_chunks = opened && in_the_chunks(code);
    if (begun)
        piclock_tree_extract_free(x);
    /* U5: the name is looked for once more, and given. */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_PUBLISH) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else if (there(to)) {
            why  = EEXIST;
            code = PICLOCK_E_EXISTS;
            report->at = PICLOCK_AT_TARGET;
        } else if (rename(partial, to) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else {
            named = 1;
        }
    }
    if (made && !named)
        swept(AT_FDCWD, partial, 0);
    if (fd >= 0)
        close(fd);
    piclock_wipe(ks, sizeof ks);
    piclock_free(x);
    piclock_free(partial);
    errno = why;
    return code;
}

/* ---- rekey ------------------------------------------------------------------ */

static int nowhere(void *ctx, const uint8_t *bytes, size_t len)
{
    (void)ctx;
    (void)bytes;
    (void)len;
    return PICLOCK_OK;
}

/* A header kept from a rekey that did not finish is written back, when that
 * cannot make things worse: when it is a header, and the file's own is
 * either broken or a header of the same stream. */
static int rekey_undone(const char *file, const char *backup, const char *beside,
                        const piclock_limits *limits, piclock_report *report)
{
    piclock_header_info kept_info, now_info;
    struct stat st;
    uint8_t kept[PICLOCK_HEADER_BYTES], now[PICLOCK_HEADER_BYTES];
    size_t got = 0;
    int fd, code = PICLOCK_E_RESTORED, why = 0;

    fd = plain_opened(backup, O_RDONLY, &st);
    if (fd < 0 || read_all(fd, kept, sizeof kept, &got) != 0) {
        why = errno;
        if (fd >= 0)
            close(fd);
        errno = why;
        report->at = PICLOCK_AT_BACKUP;
        return PICLOCK_E_FILE;
    }
    close(fd);
    if (st.st_size != PICLOCK_HEADER_BYTES || got != sizeof kept
        || piclock_header_read(kept, sizeof kept, limits, &kept_info) != PICLOCK_OK)
        return PICLOCK_E_BACKUP;

    fd = plain_opened(file, O_RDWR, &st);
    if (fd < 0 || read_all(fd, now, sizeof now, &got) != 0) {
        why = errno;
        if (fd >= 0)
            close(fd);
        errno = why;
        report->at = PICLOCK_AT_FILE;
        return PICLOCK_E_FILE;
    }
    if (got == sizeof now && piclock_header_read(now, sizeof now, limits, &now_info) == PICLOCK_OK
        && memcmp(now_info.prefix, kept_info.prefix, sizeof now_info.prefix) != 0) {
        close(fd);
        return PICLOCK_E_BACKUP;
    }
    if (step(PICLOCK_STEP_HEADER) != 0 || write_at(fd, kept, sizeof kept, 0) != 0 || flushed(fd) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_FILE;
    }
    close(fd);
    if (code == PICLOCK_E_RESTORED
        && (step(PICLOCK_STEP_DONE) != 0 || unlink(backup) != 0 || directory_flushed(beside) != 0)) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_BACKUP;
    }
    errno = why;
    return code;
}

/* The new header is held against the file it is for: it must open with the
 * new secret, and the key it gives must open the file's first chunk. */
static int rekey_proved(int fd, off_t length, const uint8_t *header, const piclock_secret *secret,
                        uint32_t longer, const piclock_limits *limits, piclock_report *report)
{
    piclock_stream_reader reader;
    uint8_t master[PICLOCK_KEY_BYTES], ks[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    uint8_t *chunk;
    size_t want, got = 0;
    int code;

    code = piclock_header_open(header, PICLOCK_HEADER_BYTES, secret, longer, limits, master, prefix);
    if (code != PICLOCK_OK) {
        report->inner = code;
        return code == PICLOCK_E_MEMORY ? code : PICLOCK_E_VERIFY;
    }
    piclock_stream_key(master, ks);
    piclock_wipe(master, sizeof master);
    chunk = (uint8_t *)piclock_malloc(PICLOCK_CHUNK_SEALED);
    if (!chunk) {
        piclock_wipe(ks, sizeof ks);
        return PICLOCK_E_MEMORY;
    }
    want = length - PICLOCK_HEADER_BYTES < PICLOCK_CHUNK_SEALED
         ? (size_t)(length - PICLOCK_HEADER_BYTES) : PICLOCK_CHUNK_SEALED;
    code = PICLOCK_E_DAMAGED;
    if (lseek(fd, PICLOCK_HEADER_BYTES, SEEK_SET) == PICLOCK_HEADER_BYTES
        && read_all(fd, chunk, want, &got) == 0 && got == want) {
        code = piclock_stream_reader_begin(&reader, ks, prefix, nowhere, NULL);
        if (code == PICLOCK_OK)
            code = piclock_stream_reader_feed(&reader, chunk, want);
        /* A chunk that is not full is the last, and the stream ends in it. */
        if (code == PICLOCK_OK && want < PICLOCK_CHUNK_SEALED)
            code = piclock_stream_reader_end(&reader);
        piclock_stream_reader_free(&reader);
    }
    piclock_wipe(ks, sizeof ks);
    piclock_wipe(chunk, PICLOCK_CHUNK_SEALED);
    piclock_free(chunk);
    if (code == PICLOCK_OK || code == PICLOCK_E_MEMORY)
        return code;
    report->inner = code;
    return PICLOCK_E_VERIFY;
}

/* The old header is written beside the file under a name of its own, is
 * flushed, and only then given the name a later run will look for. */
static int rekey_kept(const char *backup, const char *making, const char *beside,
                      const uint8_t *header)
{
    int fd, why;

    fd = open(making, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0)
        return -1;
    if (write_all(fd, header, PICLOCK_HEADER_BYTES) != 0 || flushed(fd) != 0) {
        why = errno;
        close(fd);
        (void)unlink(making);
        errno = why;
        return -1;
    }
    if (close(fd) != 0 || step(PICLOCK_STEP_BACKUP) != 0 || rename(making, backup) != 0) {
        why = errno;
        (void)unlink(making);
        errno = why;
        return -1;
    }
    return directory_flushed(beside);
}

int piclock_rekey(const char *file, const piclock_secret *old_secret, uint32_t longer,
                  const piclock_limits *limits, const piclock_secret *new_secret,
                  uint32_t radius, uint32_t width, uint32_t height,
                  const piclock_cost *cost, piclock_report *report)
{
    piclock_report none;
    struct stat st;
    uint8_t old_header[PICLOCK_HEADER_BYTES], new_header[PICLOCK_HEADER_BYTES], back[PICLOCK_HEADER_BYTES];
    char *backup, *making, *beside;
    size_t got = 0;
    int fd = -1, code = PICLOCK_OK, why = 0;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if (!file || !old_secret || !new_secret || !cost)
        return PICLOCK_E_ARGUMENT;
    backup = joined(file, ".header-backup");
    making = joined(file, ".header-backup.partial");
    beside = directory_of(file);
    if (!backup || !making || !beside) {
        if (backup)
            piclock_free(backup);
        if (making)
            piclock_free(making);
        if (beside)
            piclock_free(beside);
        return PICLOCK_E_MEMORY;
    }

    /* R1: a rekey that did not finish is undone, and this one is not made. */
    if (there(backup)) {
        code = rekey_undone(file, backup, beside, limits, report);
        why  = errno;
    }
    /* A copy that was never given its name: the file had not been touched. */
    if (code == PICLOCK_OK && there(making))
        (void)unlink(making);
    /* R2 */
    if (code == PICLOCK_OK) {
        fd = plain_opened(file, O_RDWR, &st);
        if (fd < 0 || read_all(fd, old_header, sizeof old_header, &got) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_FILE;
        }
    }
    if (code == PICLOCK_OK)
        code = piclock_header_rekey(old_header, got, old_secret, longer, limits, new_secret,
                                    radius, width, height, cost, new_header);
    /* R3 */
    if (code == PICLOCK_OK)
        code = rekey_proved(fd, st.st_size, new_header, new_secret,
                            width > height ? width : height, limits, report);
    /* R4 */
    if (code == PICLOCK_OK && rekey_kept(backup, making, beside, old_header) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_BACKUP;
    }
    /* R5 and R6: written, flushed, read back. Whatever goes wrong from here
     * the old header is put back, and the kept one is left for the next
     * run to find. */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_HEADER) != 0 || write_at(fd, new_header, sizeof new_header, 0) != 0
            || flushed(fd) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_FILE;
        } else if (lseek(fd, 0, SEEK_SET) != 0 || read_all(fd, back, sizeof back, &got) != 0
                   || got != sizeof back || memcmp(back, new_header, sizeof back) != 0) {
            why  = errno;
            code = PICLOCK_E_VERIFY;
        }
        if (code != PICLOCK_OK) {
            (void)write_at(fd, old_header, sizeof old_header, 0);
            (void)flushed(fd);
        }
    }
    /* R7 */
    if (code == PICLOCK_OK
        && (step(PICLOCK_STEP_DONE) != 0 || unlink(backup) != 0 || directory_flushed(beside) != 0)) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_BACKUP;
    }
    if (fd >= 0)
        close(fd);
    piclock_wipe(old_header, sizeof old_header);
    piclock_wipe(new_header, sizeof new_header);
    piclock_free(backup);
    piclock_free(making);
    piclock_free(beside);
    errno = why;
    return code;
}


/* ---- one file, bytes, a set of pictures, and pictures inside ---------------- */

/* What stands before one file's bytes inside the seal, and before the name
 * of one that keeps its name: how long the name is. */
#define FILE_HEAD 16
#define NAME_LEAD 2

/* Where a locked file is read from: an open file, or bytes in memory. */
typedef struct {
    int            fd;
    const uint8_t *bytes;
    size_t         len, at;
} source_in;

static int in_read(source_in *in, uint8_t *out, size_t want, size_t *got)
{
    if (in->fd >= 0)
        return read_all(in->fd, out, want, got);
    *got = in->len - in->at < want ? in->len - in->at : want;
    if (*got)
        memcpy(out, in->bytes + in->at, *got);
    in->at += *got;
    return 0;
}

/* A locked file to be read, by its path or as the bytes it is. */
static int in_opened(source_in *in, const char *from, const uint8_t *locked, size_t locked_len,
                     uint64_t *length)
{
    struct stat st;

    in->fd    = -1;
    in->bytes = locked;
    in->len   = locked_len;
    in->at    = 0;
    if (!from) {
        *length = locked_len;
        return 0;
    }
    in->fd = plain_opened(from, O_RDONLY, &st);
    if (in->fd < 0)
        return -1;
    *length = (uint64_t)st.st_size;
    return 0;
}

static void in_closed(source_in *in)
{
    if (in->fd >= 0)
        close(in->fd);
    in->fd = -1;
}

/* chunks_read, for a file or for bytes. */
static int chunks_in(source_in *in, const uint8_t *ks, const uint8_t *prefix,
                     piclock_stream_sink sink, void *ctx, piclock_report *report)
{
    piclock_stream_reader reader;
    uint8_t *piece = (uint8_t *)piclock_malloc(PIECE);
    size_t got = 0;
    int code, why = 0, lost = 0;

    if (!piece)
        return PICLOCK_E_MEMORY;
    code = piclock_stream_reader_begin(&reader, ks, prefix, sink, ctx);
    while (code == PICLOCK_OK) {
        if (in_read(in, piece, PIECE, &got) != 0) {
            why  = errno;
            lost = 1;
            report->at = PICLOCK_AT_FILE;
            code = PICLOCK_E_FILE;
            break;
        }
        if (!got)
            break;
        code = piclock_stream_reader_feed(&reader, piece, got);
    }
    if (code == PICLOCK_OK)
        code = piclock_stream_reader_end(&reader);
    if (!lost)
        why = errno;
    report->chunk = piclock_stream_reader_chunk(&reader);
    piclock_stream_reader_free(&reader);
    piclock_wipe(piece, PIECE);
    piclock_free(piece);
    errno = why;
    return code;
}

/* The pictures of a file that has its own, as they were read out of it. */
typedef struct {
    uint8_t *bytes[PICLOCK_PICTURES_MAX];
    uint8_t  hash[PICLOCK_PICTURES_MAX][PICLOCK_HASH_BYTES];
    uint32_t width[PICLOCK_PICTURES_MAX], height[PICLOCK_PICTURES_MAX];
} inside_held;

static void inside_free(inside_held *held)
{
    size_t i;

    for (i = 0; i < PICLOCK_PICTURES_MAX; i++)
        if (held->bytes[i]) {
            piclock_free(held->bytes[i]);
            held->bytes[i] = NULL;
        }
}

/* The front of a locked file read, and its pictures where it has them, each
 * held to the check the file gives for it and then hashed and measured as
 * any picture is. The source is left where the chunks begin. Every length
 * was held to its limit by piclock_front_read before anything is asked for. */
static int front_taken(source_in *in, const piclock_limits *limits, uint8_t *front, size_t *front_len,
                       piclock_front_info *info, inside_held *held)
{
    piclock_image_reader reader;
    piclock_image_info about;
    uint8_t check[PICLOCK_INSIDE_CHECK];
    size_t got = 0, more = 0, also = 0, i;
    int code;

    memset(held, 0, sizeof *held);
    if (in_read(in, front, PICLOCK_HEADER_BYTES, &got) != 0)
        return PICLOCK_E_FILE;
    code = piclock_front_more(front, got, &more);
    if (code != PICLOCK_OK)
        return code;
    if (more && in_read(in, front + PICLOCK_HEADER_BYTES, more, &also) != 0)
        return PICLOCK_E_FILE;
    *front_len = got + also;
    code = piclock_front_read(front, *front_len, limits, info);
    for (i = 0; code == PICLOCK_OK && info->inside && i < info->pictures; i++) {
        held->bytes[i] = (uint8_t *)piclock_malloc(info->inside_len[i]);
        if (!held->bytes[i]) {
            code = PICLOCK_E_MEMORY;
        } else if (in_read(in, held->bytes[i], info->inside_len[i], &got) != 0) {
            code = PICLOCK_E_FILE;
        } else if (got != info->inside_len[i]) {
            code = PICLOCK_E_DAMAGED;
        } else {
            piclock_inside_check(held->bytes[i], got, check);
            if (memcmp(check, info->inside_check[i], sizeof check) != 0)
                code = PICLOCK_E_DAMAGED;
        }
        if (code == PICLOCK_OK) {
            piclock_image_begin(&reader);
            piclock_image_feed(&reader, held->bytes[i], got);
            if (piclock_image_end(&reader, held->hash[i], &about) != PICLOCK_OK)
                code = PICLOCK_E_INSIDE;
            held->width[i]  = about.width;
            held->height[i] = about.height;
        }
    }
    if (code != PICLOCK_OK)
        inside_free(held);
    return code;
}

/* What is offered, made into what a front is opened with. Where the offer
 * says the pictures are inside it brings clicks alone, and each picture's
 * hash and size are those of the picture that was read out of the file.
 * Where the file has none there, they are nothing at all: the front then
 * refuses the offer for what it is, before anything is derived.
 *
 * Clicks that came as one run are dealt out to the pictures by what the
 * file says each takes. A run that is not as long as all of them together
 * is dealt to none: every picture is then offered no clicks, which no
 * picture takes, and the front refuses the number of them after whatever it
 * refuses first. */
static void offer_made(const piclock_set *offer, const piclock_front_info *info, const inside_held *held,
                       piclock_picture *pictures, piclock_set *made)
{
    static const uint8_t nothing[PICLOCK_HASH_BYTES];
    size_t i, all = 0, at = 0;
    int dealt;

    *made = *offer;
    made->pictures = pictures;
    made->run      = 0;
    if (offer->run) {
        for (i = 0; i < info->pictures; i++)
            all += info->clicks[i];
        dealt = all == offer->pictures[0].count;
        made->count = info->pictures;
        for (i = 0; i < info->pictures; i++) {
            pictures[i]        = offer->pictures[0];
            pictures[i].clicks = offer->pictures[0].clicks + (dealt ? at : 0);
            pictures[i].count  = dealt ? info->clicks[i] : 0;
            at += info->clicks[i];
        }
    } else {
        for (i = 0; i < offer->count; i++)
            pictures[i] = offer->pictures[i];
    }
    for (i = 0; i < made->count; i++) {
        if (!offer->inside)
            continue;
        if (info->inside && i < info->pictures) {
            pictures[i].image_hash = held->hash[i];
            pictures[i].width      = held->width[i];
            pictures[i].height     = held->height[i];
        } else {
            pictures[i].image_hash = nothing;
            pictures[i].width      = 1;
            pictures[i].height     = 1;
        }
    }
}

/* A locked file opened: its front read, its pictures where it has them, and
 * the one derivation. The source is left where the chunks begin, with the
 * key that opens them. */
static int opened_with(source_in *in, const piclock_set *offer, const piclock_limits *limits,
                       uint8_t *ks, uint8_t *prefix, piclock_front_info *info, piclock_report *report)
{
    uint8_t front[PICLOCK_FRONT_MAX], master[PICLOCK_KEY_BYTES];
    piclock_picture pictures[PICLOCK_PICTURES_MAX];
    piclock_set made;
    inside_held held;
    size_t front_len = 0;
    int code, why;

    if (!offer->pictures || offer->count < 1 || offer->count > PICLOCK_PICTURES_MAX
        || (offer->run && (!offer->inside || offer->count != 1 || !offer->pictures[0].clicks)))
        return PICLOCK_E_ARGUMENT;
    code = front_taken(in, limits, front, &front_len, info, &held);
    why  = errno;
    if (code == PICLOCK_E_FILE)
        report->at = PICLOCK_AT_FILE;
    if (code == PICLOCK_OK) {
        offer_made(offer, info, &held, pictures, &made);
        code = piclock_front_open(front, front_len, &made, limits, master, prefix);
        why  = errno;
        inside_free(&held);
    }
    if (code == PICLOCK_OK) {
        piclock_stream_key(master, ks);
        report->holds = info->holds;
    }
    piclock_wipe(master, sizeof master);
    piclock_wipe(pictures, sizeof pictures);
    errno = why;
    return code;
}

/* Where one file's bytes, or bare bytes, go as the chunks give them up: to
 * a file, into memory, or nowhere. They are counted and hashed on the way,
 * and the sixteen bytes that stand before a file's own are kept apart, as
 * is the name that follows them where the file keeps one.
 *
 * A file that is made under its own name has no path until that name has
 * been read. under is then the directory it is made in, or beside the
 * locked file it is made beside, and it is made, as its path with .partial
 * after it, when the last byte of the name has come. */
typedef struct {
    piclock_blake2b_state hash;
    uint8_t  head[FILE_HEAD], lead[NAME_LEAD], name[PICLOCK_NAME_MAX + 1];
    size_t   have, lead_have, name_len, name_have, kept_len, kept_room;
    uint8_t *kept;
    uint64_t bytes;
    int      holds, fd, keep, failed, why;
    int      named, name_whole, made, at;
    const char *under, *beside;
    char    *target, *partial;
    piclock_tree_note note;
    void    *note_ctx;
} plain_out;

static void plain_begun(plain_out *p, int holds, int named, int fd, int keep)
{
    memset(p, 0, sizeof *p);
    p->holds = holds;
    p->named = holds == PICLOCK_HOLDS_FILE && named;
    p->fd    = fd;
    p->keep  = keep;
    (void)piclock_blake2b_init(&p->hash, PICLOCK_TREE_DIGEST, NULL, 0, NULL, NULL);
}

/* The file that is made under its own name, now that the name is known.
 * Neither its path nor that with .partial after it may be taken. */
static int plain_made(plain_out *p)
{
    int why;

#if defined(_WIN32)
    /* Asked of the system, such a name would become another name or none. */
    if (piclock_name_windows(p->name, p->name_len)) {
        if (p->note)
            p->note(p->note_ctx, PICLOCK_NOTE_UNHELD, p->name, p->name_len, 0);
        return PICLOCK_E_NAME;
    }
#endif
    p->target  = p->under ? piclock_path_under(p->under, p->name, p->name_len)
                          : piclock_path_beside(p->beside, p->name, p->name_len);
    p->partial = p->target ? joined(p->target, ".partial") : NULL;
    if (!p->partial)
        return PICLOCK_E_MEMORY;
    if (there(p->target) || there(p->partial)) {
        p->at     = there(p->target) ? PICLOCK_AT_TARGET : PICLOCK_AT_PARTIAL;
        p->failed = 1;
        p->why    = EEXIST;
        return PICLOCK_E_EXISTS;
    }
    if (step(PICLOCK_STEP_MAKE) == 0)
        p->fd = open(p->partial, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (p->fd < 0) {
        why       = errno;
        p->at     = PICLOCK_AT_PARTIAL;
        p->failed = 1;
        p->why    = why;
#ifdef EILSEQ
        /* A name the disk will not take as text, as a Mac says of one that
         * is not UTF-8. */
        if (why == EILSEQ) {
            if (p->note)
                p->note(p->note_ctx, PICLOCK_NOTE_UNHELD, p->name, p->name_len, why);
            return PICLOCK_E_NAME;
        }
#endif
        return why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
    }
    p->made = 1;
    return PICLOCK_OK;
}

/* The name that stands after a file's sixteen bytes: two bytes that say how
 * long it is, and then the name. What is left of bytes when it has all
 * come is the file's own. */
static int plain_name(plain_out *p, const uint8_t **bytes, size_t *len)
{
    size_t take;

    while (*len && p->lead_have < NAME_LEAD) {
        p->lead[p->lead_have++] = **bytes;
        (*bytes)++;
        (*len)--;
    }
    if (p->lead_have < NAME_LEAD)
        return PICLOCK_OK;
    p->name_len = (size_t)p->lead[0] | ((size_t)p->lead[1] << 8);
    if (p->name_len < 1 || p->name_len > PICLOCK_NAME_MAX)
        return PICLOCK_E_ARCHIVE;
    take = *len < p->name_len - p->name_have ? *len : p->name_len - p->name_have;
    if (take)
        memcpy(p->name + p->name_have, *bytes, take);
    p->name_have += take;
    *bytes       += take;
    *len         -= take;
    if (p->name_have < p->name_len)
        return PICLOCK_OK;
    p->name[p->name_len] = 0;
    p->name_whole        = 1;
    if (!piclock_name_fits(p->name, p->name_len))
        return PICLOCK_E_ARCHIVE;
    return p->under || p->beside ? plain_made(p) : PICLOCK_OK;
}

static int to_plain(void *ctx, const uint8_t *bytes, size_t len)
{
    plain_out *p = (plain_out *)ctx;
    uint8_t *grown;
    size_t take, room;

    if (len)
        piclock_blake2b_update(&p->hash, bytes, len);
    if (p->holds == PICLOCK_HOLDS_FILE && p->have < FILE_HEAD) {
        take = len < FILE_HEAD - p->have ? len : FILE_HEAD - p->have;
        memcpy(p->head + p->have, bytes, take);
        p->have += take;
        bytes   += take;
        len     -= take;
    }
    if (p->named && !p->name_whole && p->have == FILE_HEAD) {
        int code = plain_name(p, &bytes, &len);

        if (code != PICLOCK_OK)
            return code;
    }
    if (!len)
        return PICLOCK_OK;
    p->bytes += len;
    if (p->fd >= 0 && (step(PICLOCK_STEP_PIECE) != 0 || write_all(p->fd, bytes, len) != 0)) {
        p->failed = 1;
        p->why    = errno;
        return PICLOCK_E_FILE;
    }
    if (p->keep) {
        if (p->bytes > PICLOCK_BYTES_MAX)
            return PICLOCK_E_MEMORY;
        if (len > p->kept_room - p->kept_len) {
            room  = (p->kept_room + len) * 2 + 4096;
            grown = (uint8_t *)piclock_malloc(room);
            if (!grown)
                return PICLOCK_E_MEMORY;
            if (p->kept_len)
                memcpy(grown, p->kept, p->kept_len);
            if (p->kept) {
                piclock_wipe(p->kept, p->kept_room);
                piclock_free(p->kept);
            }
            p->kept      = grown;
            p->kept_room = room;
        }
        memcpy(p->kept + p->kept_len, bytes, len);
        p->kept_len += len;
    }
    return PICLOCK_OK;
}

static void plain_free(plain_out *p)
{
    if (p->kept) {
        piclock_wipe(p->kept, p->kept_room);
        piclock_free(p->kept);
        p->kept = NULL;
    }
    if (p->target)
        piclock_free(p->target);
    if (p->partial)
        piclock_free(p->partial);
    p->target = p->partial = NULL;
}

static uint32_t head_32(const uint8_t *at)
{
    return (uint32_t)at[0] | ((uint32_t)at[1] << 8) | ((uint32_t)at[2] << 16) | ((uint32_t)at[3] << 24);
}

static void head_put_32(uint8_t *at, uint32_t v)
{
    at[0] = (uint8_t)v;
    at[1] = (uint8_t)(v >> 8);
    at[2] = (uint8_t)(v >> 16);
    at[3] = (uint8_t)(v >> 24);
}

/* What the sixteen bytes say, into a report, and the name after them where
 * the file keeps one. 0 when they were not all there, or say what none
 * written here says: the permission bits are the nine, as they are in a
 * tree, and a setuid, setgid or sticky bit is never kept and never given
 * back. */
static int head_read(const plain_out *p, piclock_report *report)
{
    uint64_t seconds;

    if (p->have != FILE_HEAD || (p->named && !p->name_whole))
        return 0;
    report->named    = p->named;
    report->name_len = p->named ? p->name_len : 0;
    memcpy(report->name, p->name, sizeof report->name);
    report->mode        = head_32(p->head);
    seconds             = (uint64_t)head_32(p->head + 4) | ((uint64_t)head_32(p->head + 8) << 32);
    report->seconds     = (int64_t)seconds;
    report->nanoseconds = head_32(p->head + 12);
    return report->mode <= 0777 && report->nanoseconds < 1000000000;
}

/* A locked file read whole with nothing written anywhere, whatever it
 * holds. sum is given the 32 bytes that say what was sealed: the digest at
 * the end of a tree, or a hash of everything else. */
static int read_any(source_in *in, const piclock_set *offer, const piclock_limits *limits,
                    const piclock_tree_events *events, void *ctx, piclock_report *report, uint8_t *sum)
{
    piclock_tree_parser parser;
    piclock_front_info info;
    parser_in tree;
    plain_out plain;
    uint8_t ks[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    int code, why;

    code = opened_with(in, offer, limits, ks, prefix, &info, report);
    if (code != PICLOCK_OK)
        return code;
    if (info.holds == PICLOCK_HOLDS_DIRECTORY) {
        memset(&tree, 0, sizeof tree);
        tree.parser = &parser;
        code = piclock_tree_parser_begin(&parser, events, ctx);
        if (code == PICLOCK_OK)
            code = chunks_in(in, ks, prefix, to_parser, &tree, report);
        if (code == PICLOCK_OK)
            code = piclock_tree_parser_end(&parser, &report->records, &report->bytes);
        why = errno;
        if (code == PICLOCK_OK) {
            memcpy(report->digest, tree.end.last, sizeof report->digest);
            if (sum)
                memcpy(sum, tree.end.last, PICLOCK_TREE_DIGEST);
        }
        piclock_tree_parser_free(&parser);
    } else {
        plain_begun(&plain, info.holds, info.named, -1, 0);
        code = chunks_in(in, ks, prefix, to_plain, &plain, report);
        why  = errno;
        if (code == PICLOCK_OK && info.holds == PICLOCK_HOLDS_FILE && !head_read(&plain, report))
            code = PICLOCK_E_ARCHIVE;
        if (code == PICLOCK_OK) {
            report->records = 1;
            report->bytes   = plain.bytes;
            piclock_blake2b_final(&plain.hash, report->digest);
            if (sum)
                memcpy(sum, report->digest, PICLOCK_TREE_DIGEST);
        }
    }
    report->in_chunks = in_the_chunks(code);
    piclock_wipe(ks, sizeof ks);
    errno = why;
    return code;
}

int piclock_verify_set(const char *from, const uint8_t *locked, size_t locked_len,
                       const piclock_set *offer, const piclock_limits *limits,
                       const piclock_tree_events *events, void *ctx, piclock_report *report)
{
    piclock_report none;
    source_in in;
    int code, why;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if ((!from && !locked) || (from && locked) || !offer)
        return PICLOCK_E_ARGUMENT;
    if (in_opened(&in, from, locked, locked_len, &report->length) != 0) {
        report->at = PICLOCK_AT_FILE;
        return PICLOCK_E_FILE;
    }
    code = read_any(&in, offer, limits, events, ctx, report, NULL);
    why  = errno;
    in_closed(&in);
    errno = why;
    return code;
}

int piclock_info_set(const char *from, const uint8_t *locked, size_t locked_len,
                     const piclock_limits *limits, piclock_front_info *info, uint64_t *length)
{
    uint8_t front[PICLOCK_FRONT_MAX];
    source_in in;
    uint64_t long_as = 0;
    size_t got = 0, more = 0, also = 0;
    int code = PICLOCK_OK, why = 0;

    if ((!from && !locked) || (from && locked) || !info)
        return PICLOCK_E_ARGUMENT;
    if (in_opened(&in, from, locked, locked_len, &long_as) != 0)
        return PICLOCK_E_FILE;
    if (in_read(&in, front, PICLOCK_HEADER_BYTES, &got) != 0)
        code = PICLOCK_E_FILE;
    if (code == PICLOCK_OK)
        code = piclock_front_more(front, got, &more);
    if (code == PICLOCK_OK && more && in_read(&in, front + PICLOCK_HEADER_BYTES, more, &also) != 0)
        code = PICLOCK_E_FILE;
    why = errno;
    in_closed(&in);
    if (code == PICLOCK_OK)
        code = piclock_front_read(front, got + also, limits, info);
    if (length)
        *length = long_as;
    errno = why;
    return code;
}

int piclock_pictures(const char *from, const uint8_t *locked, size_t locked_len,
                     const piclock_limits *limits,
                     uint8_t *bytes[PICLOCK_PICTURES_MAX], size_t len[PICLOCK_PICTURES_MAX],
                     size_t *count)
{
    uint8_t front[PICLOCK_FRONT_MAX];
    piclock_front_info info;
    inside_held held;
    source_in in;
    uint64_t long_as = 0;
    size_t front_len = 0, i;
    int code, why;

    if ((!from && !locked) || (from && locked) || !bytes || !len || !count)
        return PICLOCK_E_ARGUMENT;
    *count = 0;
    if (in_opened(&in, from, locked, locked_len, &long_as) != 0)
        return PICLOCK_E_FILE;
    code = front_taken(&in, limits, front, &front_len, &info, &held);
    why  = errno;
    in_closed(&in);
    if (code == PICLOCK_OK && info.inside) {
        for (i = 0; i < info.pictures; i++) {
            bytes[i] = held.bytes[i];
            len[i]   = info.inside_len[i];
        }
        *count = info.pictures;
    }
    errno = why;
    return code;
}

/* A picture that goes inside is the picture of the key: its bytes hash to
 * the hash it was given with, and say the size it was given with. Whoever
 * opens the file has those bytes and nothing said beside them. */
static int inside_is(const uint8_t *bytes, const piclock_picture *p)
{
    piclock_image_reader reader;
    piclock_image_info about;
    uint8_t hash[PICLOCK_HASH_BYTES];

    if (!bytes || !p->image_hash)
        return PICLOCK_E_ARGUMENT;
    if (p->inside < 1 || p->inside > PICLOCK_INSIDE_ONE_MAX)
        return PICLOCK_E_INSIDE;
    piclock_image_begin(&reader);
    piclock_image_feed(&reader, bytes, p->inside);
    if (piclock_image_end(&reader, hash, &about) != PICLOCK_OK)
        return PICLOCK_E_INSIDE;
    return memcmp(hash, p->image_hash, sizeof hash) == 0 && about.width == p->width && about.height == p->height
        ? PICLOCK_OK : PICLOCK_E_ARGUMENT;
}

/* Where a locked file is written as it is made: to a file, or into memory. */
typedef struct {
    int      fd, failed, why;
    uint8_t *kept;
    size_t   kept_len, kept_room;
} locked_out;

static int to_locked(void *ctx, const uint8_t *bytes, size_t len)
{
    locked_out *out = (locked_out *)ctx;
    uint8_t *grown;
    size_t room;

    if (out->fd >= 0) {
        if (write_all(out->fd, bytes, len) != 0) {
            out->failed = 1;
            out->why    = errno;
            return PICLOCK_E_FILE;
        }
        return PICLOCK_OK;
    }
    if (len > out->kept_room - out->kept_len) {
        room  = (out->kept_room + len) * 2 + 4096;
        grown = (uint8_t *)piclock_malloc(room);
        if (!grown)
            return PICLOCK_E_MEMORY;
        if (out->kept_len)
            memcpy(grown, out->kept, out->kept_len);
        if (out->kept)
            piclock_free(out->kept);
        out->kept      = grown;
        out->kept_room = room;
    }
    memcpy(out->kept + out->kept_len, bytes, len);
    out->kept_len += len;
    return PICLOCK_OK;
}

/* What is sealed of one file or of bytes, hashed as it goes in. */
typedef struct {
    piclock_stream_writer *writer;
    piclock_blake2b_state  hash;
} plain_in;

static int plain_fed(plain_in *p, const uint8_t *bytes, size_t len)
{
    if (!len)
        return PICLOCK_OK;
    piclock_blake2b_update(&p->hash, bytes, len);
    return piclock_stream_writer_feed(p->writer, bytes, len);
}

/* One file sealed: the sixteen bytes that say what it is, its name where it
 * keeps one, and then its bytes. It is read once, through the handle it was
 * looked at by, and must be when its last byte has been read what it was
 * when it was opened. */
static int file_sealed(int fd, const struct stat *was, const uint8_t *name, size_t name_len,
                       plain_in *p, uint64_t *bytes, int *source_lost)
{
    struct stat now;
    uint8_t head[FILE_HEAD], lead[NAME_LEAD], *piece = (uint8_t *)piclock_malloc(PIECE);
    uint64_t seconds = (uint64_t)(int64_t)was->st_mtime;
    size_t got = 0;
    int code;

    if (!piece)
        return PICLOCK_E_MEMORY;
    head_put_32(head, (uint32_t)(was->st_mode & 0777));
    head_put_32(head + 4, (uint32_t)seconds);
    head_put_32(head + 8, (uint32_t)(seconds >> 32));
    head_put_32(head + 12, nanoseconds_of(was));
    code = plain_fed(p, head, sizeof head);
    if (code == PICLOCK_OK && name) {
        lead[0] = (uint8_t)name_len;
        lead[1] = (uint8_t)(name_len >> 8);
        code = plain_fed(p, lead, sizeof lead);
        if (code == PICLOCK_OK)
            code = plain_fed(p, name, name_len);
    }
    while (code == PICLOCK_OK) {
        if (read_all(fd, piece, PIECE, &got) != 0) {
            *source_lost = 1;
            code = PICLOCK_E_FILE;
            break;
        }
        if (!got)
            break;
        *bytes += got;
        code = plain_fed(p, piece, got);
    }
    if (code == PICLOCK_OK && (fstat(fd, &now) != 0 || now.st_size != was->st_size
                               || now.st_mtime != was->st_mtime || nanoseconds_of(&now) != nanoseconds_of(was)
                               || *bytes != (uint64_t)was->st_size))
        code = PICLOCK_E_CHANGED;
    piclock_wipe(piece, PIECE);
    piclock_free(piece);
    return code;
}

int piclock_lock_set(const piclock_what *what, const char *to, const piclock_set *set,
                     const uint8_t *const *inside, const piclock_cost *cost,
                     const piclock_limits *limits, const piclock_lock_options *options,
                     uint8_t **locked, size_t *locked_len, piclock_report *report)
{
    piclock_report none, back;
    piclock_tree_options first, second;
    piclock_tree_totals totals;
    piclock_front_info info;
    piclock_stream_writer writer;
    piclock_picture pictures[PICLOCK_PICTURES_MAX];
    piclock_set made;
    sealer_in tree;
    plain_in plain;
    locked_out out;
    source_in again;
    struct stat st, source_st;
    uint8_t front[PICLOCK_FRONT_MAX], master[PICLOCK_KEY_BYTES], ks[PICLOCK_KEY_BYTES];
    uint8_t sum[PICLOCK_TREE_DIGEST], back_sum[PICLOCK_TREE_DIGEST];
    uint64_t sealed_bytes = 0;
    off_t chunks_at;
    size_t front_len = 0, i, name_len = 0;
    const uint8_t *name = NULL;
    char *partial = NULL, *beside = NULL;
    int fd = -1, source = -1, made_file = 0, named = 0, lost = 0, code = PICLOCK_OK, why = 0;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if (!what || !set || !cost || !set->pictures || set->count < 1 || set->count > PICLOCK_PICTURES_MAX
        || what->holds < PICLOCK_HOLDS_DIRECTORY || what->holds > PICLOCK_HOLDS_BYTES
        || (what->holds == PICLOCK_HOLDS_BYTES ? (what->len && !what->bytes) : !what->path)
        || (!to && (what->holds != PICLOCK_HOLDS_BYTES || !locked || !locked_len))
        || (set->inside && !inside) || set->run
        || (options && options->remove && what->holds != PICLOCK_HOLDS_DIRECTORY))
        return PICLOCK_E_ARGUMENT;
    /* The name one file keeps: the one it is given, or the last part of its
     * path, which is held to the rules of a name once the file has opened. */
    if (what->holds == PICLOCK_HOLDS_FILE && !what->nameless) {
        name     = what->name;
        name_len = what->name_len;
        if (name && !piclock_name_fits(name, name_len))
            return PICLOCK_E_ARGUMENT;
        if (!name)
            name = (const uint8_t *)piclock_name_of(what->path, &name_len);
    }
    if (what->holds == PICLOCK_HOLDS_BYTES && what->len > PICLOCK_BYTES_MAX)
        return PICLOCK_E_MEMORY;
    if (to) {
        partial = joined(to, ".partial");
        beside  = directory_of(to);
        if (!partial || !beside) {
            if (partial)
                piclock_free(partial);
            if (beside)
                piclock_free(beside);
            return PICLOCK_E_MEMORY;
        }
    }
    memset(&totals, 0, sizeof totals);
    memset(&first, 0, sizeof first);
    memset(&second, 0, sizeof second);
    memset(&tree, 0, sizeof tree);
    memset(&out, 0, sizeof out);
    memset(&back, 0, sizeof back);
    memset(&st, 0, sizeof st);
    memset(&source_st, 0, sizeof source_st);
    out.fd = -1;
    if (options) {
        first.note     = options->note;
        first.note_ctx = options->note_ctx;
    }
    second.note     = second_note;
    second.note_ctx = (void *)options;

    /* The set as it goes into the front: what it holds is what is locked,
     * and each picture that goes inside has the check of its bytes. */
    made          = *set;
    made.pictures = pictures;
    made.holds    = what->holds;
    made.named    = name != NULL;
    for (i = 0; i < set->count; i++) {
        pictures[i] = set->pictures[i];
        if (set->inside && code == PICLOCK_OK) {
            code = inside_is(inside[i], pictures + i);
            if (code == PICLOCK_OK)
                piclock_inside_check(inside[i], pictures[i].inside, pictures[i].inside_check);
        }
    }

    /* Neither name is taken. */
    if (code == PICLOCK_OK && to) {
        if (there(to)) {
            report->at = PICLOCK_AT_TARGET;
            code = PICLOCK_E_EXISTS;
        } else if (there(partial)) {
            report->at = PICLOCK_AT_PARTIAL;
            code = PICLOCK_E_EXISTS;
        }
    }
    /* A front for this file and no other. */
    if (code == PICLOCK_OK)
        code = piclock_front_make(&made, cost, limits, front, sizeof front, &front_len, master);
    if (code == PICLOCK_OK)
        code = piclock_front_read(front, front_len, limits, &info);
    /* What is locked is looked at before anything is made. */
    if (code == PICLOCK_OK && what->holds == PICLOCK_HOLDS_DIRECTORY) {
        code = piclock_tree_check(what->path, &first, &totals);
        why  = errno;
        if (code == PICLOCK_E_FILE)
            report->at = PICLOCK_AT_SOURCE;
    }
    if (code == PICLOCK_OK && what->holds == PICLOCK_HOLDS_FILE) {
        source = plain_opened(what->path, O_RDONLY | O_NOFOLLOW, &source_st);
        if (source < 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_SOURCE;
        } else if (name && !piclock_name_fits(name, name_len)) {
            code = PICLOCK_E_ARGUMENT;
        }
    }
    /* The file it is made in, beside its name. In memory there is none. */
    if (code == PICLOCK_OK && to) {
        if (step(PICLOCK_STEP_MAKE) == 0)
            fd = open(partial, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0 || fstat(fd, &st) != 0) {
            why  = errno;
            code = fd < 0 && why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        }
        made_file = fd >= 0;
        out.fd    = fd;
    }
    /* The front, the pictures where they go inside, and then what is locked,
     * sealed as it is read. */
    if (code == PICLOCK_OK)
        code = to_locked(&out, front, front_len);
    for (i = 0; code == PICLOCK_OK && set->inside && i < set->count; i++)
        code = to_locked(&out, inside[i], pictures[i].inside);
    if (code == PICLOCK_OK) {
        piclock_stream_key(master, ks);
        code = piclock_stream_writer_begin(&writer, ks, info.prefix, to_locked, &out);
        if (code == PICLOCK_OK && what->holds == PICLOCK_HOLDS_DIRECTORY) {
            second.leave_out    = made_file;
            second.leave_device = (uint64_t)st.st_dev;
            second.leave_inode  = (uint64_t)st.st_ino;
            tree.writer = &writer;
            code = piclock_tree_write(what->path, &second, to_sealer, &tree, &totals);
            lost = code == PICLOCK_E_FILE && !out.failed;
            if (code == PICLOCK_OK && tree.end.have == sizeof tree.end.last)
                memcpy(sum, tree.end.last, sizeof sum);
        } else if (code == PICLOCK_OK) {
            plain.writer = &writer;
            (void)piclock_blake2b_init(&plain.hash, PICLOCK_TREE_DIGEST, NULL, 0, NULL, NULL);
            if (what->holds == PICLOCK_HOLDS_FILE) {
                code = file_sealed(source, &source_st, name, name_len, &plain, &sealed_bytes, &lost);
            } else {
                code = plain_fed(&plain, what->bytes, what->len);
                sealed_bytes = what->len;
            }
            totals.records = 1;
            totals.bytes   = sealed_bytes;
            piclock_blake2b_final(&plain.hash, sum);
        }
        if (code == PICLOCK_OK)
            code = piclock_stream_writer_end(&writer);
        why = out.failed ? out.why : errno;
        piclock_stream_writer_free(&writer);
        piclock_wipe(ks, sizeof ks);
        if (code == PICLOCK_E_FILE)
            report->at = lost ? PICLOCK_AT_SOURCE : PICLOCK_AT_PARTIAL;
    } else if (code == PICLOCK_E_FILE && out.failed) {
        why = out.why;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (source >= 0)
        close(source);
    if (code == PICLOCK_OK && fd >= 0 && (step(PICLOCK_STEP_SYNC) != 0 || flushed(fd) != 0)) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (fd >= 0 && close(fd) != 0 && code == PICLOCK_OK) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    /* Read back whole, with the same set: a second derivation. It must hold
     * what was just sealed. */
    if (code == PICLOCK_OK && to && step(PICLOCK_STEP_CHECK) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (code == PICLOCK_OK) {
        if (in_opened(&again, to ? partial : NULL, out.kept, out.kept_len, &back.length) != 0) {
            report->inner = PICLOCK_E_FILE;
        } else {
            report->inner = read_any(&again, &made, limits, NULL, NULL, &back, back_sum);
            in_closed(&again);
        }
        why = errno;
        if (report->inner != PICLOCK_OK || back.records != totals.records || back.bytes != totals.bytes
            || memcmp(back_sum, sum, sizeof sum) != 0) {
            report->chunk     = back.chunk;
            report->in_chunks = back.in_chunks;
            code = report->inner == PICLOCK_E_MEMORY ? PICLOCK_E_MEMORY : PICLOCK_E_VERIFY;
        }
    }
    if (code == PICLOCK_OK && to) {
        if (step(PICLOCK_STEP_PUBLISH) != 0 || named_as(partial, to) != 0) {
            why  = errno;
            code = why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else {
            named = 1;
            if (directory_flushed(beside) != 0) {
                why  = errno;
                code = PICLOCK_E_FILE;
                report->at = PICLOCK_AT_TARGET;
            }
        }
    }
    if (code == PICLOCK_OK || named) {
        report->records = back.records;
        report->bytes   = back.bytes;
        report->length  = back.length;
        report->holds   = what->holds;
        report->named    = back.named;
        report->name_len = back.name_len;
        memcpy(report->name, back.name, sizeof report->name);
        memcpy(report->digest, back.digest, sizeof report->digest);
    }
    if (code == PICLOCK_OK && !to) {
        *locked     = out.kept;
        *locked_len = out.kept_len;
        out.kept    = NULL;
    }
    if (code == PICLOCK_OK && options && options->remove) {
        /* The chunks begin after the front and whatever pictures are inside. */
        chunks_at = (off_t)front_len;
        for (i = 0; set->inside && i < set->count; i++)
            chunks_at += (off_t)pictures[i].inside;
        source_taken(what->path, to, master, info.prefix, options, report, chunks_at);
    }
    if (made_file && !named)
        (void)unlink(partial);
    if (out.kept)
        piclock_free(out.kept);
    piclock_wipe(master, sizeof master);
    piclock_wipe(front, sizeof front);
    piclock_wipe(pictures, sizeof pictures);
    if (partial)
        piclock_free(partial);
    if (beside)
        piclock_free(beside);
    errno = why;
    return code;
}

/* When a file that was unlocked was last changed, put on the file that was
 * made of it: that time, or the nearest this system's clock holds and the
 * system will set, which is then counted and told. When it was last read is
 * left as the system has it, as it is for everything in a directory. */
static int file_timed(int fd, piclock_report *report, piclock_tree_note note, void *note_ctx)
{
    int64_t seconds = piclock_clock_nearest(report->seconds);
    uint32_t nanoseconds = seconds == report->seconds ? report->nanoseconds : 0;
    int another = seconds != report->seconds;
    int given = piclock_time_give(fd, &seconds, &nanoseconds);

    if (given < 0)
        return -1;
    if (another || given > 0) {
        report->times++;
        if (note)
            note(note_ctx, PICLOCK_NOTE_TIME, (const uint8_t *)"", 0, 0);
    }
    return 0;
}

/* 1 for a directory that is there, by whatever name it is reached. Windows
 * is asked of a link as the link it is, and a link there is a name that is
 * taken. */
static int is_directory(const char *path)
{
    struct stat st;

#if defined(_WIN32)
    return lstat(path, &st) == 0 && S_ISDIR(st.st_mode);
#else
    return stat(path, &st) == 0 && S_ISDIR(st.st_mode);
#endif
}

/* An unlock, to a name that is given or, with beside, under the name the
 * file kept, beside the locked file. */
static int unlocked(const char *from, const uint8_t *locked, size_t locked_len,
                    const char *to, int beside, const piclock_set *offer, const piclock_limits *limits,
                    piclock_tree_note note, void *note_ctx,
                    uint8_t **bytes, size_t *len, piclock_report *report)
{
    piclock_report none;
    piclock_tree_extractor *x = NULL;
    piclock_front_info info;
    filler f;
    plain_out plain;
    source_in in;
    uint8_t ks[PICLOCK_KEY_BYTES], prefix[PICLOCK_PREFIX_BYTES];
    char *partial = NULL;
    const char *target = to;
    int fd = -1, made = 0, named = 0, begun = 0, opened = 0, is_dir = 0, into = 0, keep, holds, code = PICLOCK_OK, why = 0;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if ((!from && !locked) || (from && locked) || !offer
        || offer->holds < PICLOCK_HOLDS_ANY || offer->holds > PICLOCK_HOLDS_BYTES
        || (beside ? !from || to != NULL
                   : !to && (offer->holds != PICLOCK_HOLDS_BYTES || !bytes || !len)))
        return PICLOCK_E_ARGUMENT;
    holds = offer->holds;
    keep  = !to && !beside;
    /* Whether the file is made under the name it kept is the locked file's
     * to say, and it says so to anyone, with nothing derived. */
    if (beside || (to && is_directory(to))) {
        code = piclock_info_set(from, locked, locked_len, limits, &info, NULL);
        into = code == PICLOCK_OK && info.holds == PICLOCK_HOLDS_FILE && info.named;
        if (beside && code != PICLOCK_OK) {
            report->at = PICLOCK_AT_FILE;
            return code;
        }
        if (beside && !into)
            return PICLOCK_E_HOLDS;
        code = PICLOCK_OK;
    }
    memset(&f, 0, sizeof f);
    plain_begun(&plain, holds, 0, -1, keep);
    if (to && !into) {
        partial = joined(to, ".partial");
        if (!partial)
            return PICLOCK_E_MEMORY;
    }
    f.note     = note;
    f.note_ctx = note_ctx;
    in.fd      = -1;

    /* Neither name is taken. */
    if (to && !into && there(to)) {
        report->at = PICLOCK_AT_TARGET;
        code = PICLOCK_E_EXISTS;
    } else if (to && !into && there(partial)) {
        report->at = PICLOCK_AT_PARTIAL;
        code = PICLOCK_E_EXISTS;
    }
    /* A wrong secret, and a file that holds another thing, stop here with
     * nothing made. */
    if (code == PICLOCK_OK && in_opened(&in, from, locked, locked_len, &report->length) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_FILE;
    }
    if (code == PICLOCK_OK) {
        code = opened_with(&in, offer, limits, ks, prefix, &info, report);
        why  = errno;
        opened = code == PICLOCK_OK;
    }
    /* What it holds is the file's to say, where the caller left it open. */
    if (code == PICLOCK_OK) {
        holds  = info.holds;
        is_dir = holds == PICLOCK_HOLDS_DIRECTORY;
        plain_begun(&plain, holds, info.named, -1, keep);
        /* A file made under its own name is made when the name has been
         * read out of it. One that turns out to keep none is not what was
         * looked at above. */
        if (into && !plain.named) {
            code = PICLOCK_E_HOLDS;
        } else if (into) {
            plain.under    = to;
            plain.beside   = to ? NULL : from;
            plain.note     = note;
            plain.note_ctx = note_ctx;
        }
        if (is_dir) {
            x = (piclock_tree_extractor *)piclock_malloc(sizeof *x);
            if (!x)
                code = PICLOCK_E_MEMORY;
            f.x = x;
        }
    }
    if (code == PICLOCK_OK && to && !into) {
        if (step(PICLOCK_STEP_MAKE) != 0) {
            code = PICLOCK_E_FILE;
        } else if (is_dir) {
            code = mkdir(partial, 0700) == 0 ? PICLOCK_OK : PICLOCK_E_FILE;
        } else {
            fd   = open(partial, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
            code = fd >= 0 ? PICLOCK_OK : PICLOCK_E_FILE;
        }
        if (code != PICLOCK_OK) {
            why  = errno;
            code = why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        } else {
            made = 1;
        }
    }
    /* Filled as the chunks prove sound. */
    if (code == PICLOCK_OK && is_dir) {
        code = piclock_tree_extract_begin(x, partial);
        why  = errno;
        begun = code == PICLOCK_OK;
        if (begun)
            piclock_tree_extract_tell(x, note, note_ctx);
        if (code == PICLOCK_E_FILE)
            report->at = PICLOCK_AT_PARTIAL;
        if (code == PICLOCK_OK) {
            code = chunks_in(&in, ks, prefix, to_filler, &f, report);
            why  = f.failed ? f.why : errno;
            if (code == PICLOCK_E_FILE && f.failed)
                report->at = PICLOCK_AT_PARTIAL;
        }
        if (code == PICLOCK_OK) {
            code = piclock_tree_extract_end(x, &report->records, &report->bytes);
            why  = errno;
            report->times = x->times;
            if (code == PICLOCK_E_FILE)
                report->at = PICLOCK_AT_PARTIAL;
        }
    } else if (code == PICLOCK_OK) {
        plain.fd = fd;
        code = chunks_in(&in, ks, prefix, to_plain, &plain, report);
        why  = plain.failed ? plain.why : errno;
        if (plain.at)
            report->at = plain.at;
        else if (code == PICLOCK_E_FILE && plain.failed)
            report->at = PICLOCK_AT_PARTIAL;
        if (into) {
            /* What was made under the file's own name, if the name came. */
            fd     = plain.fd;
            made   = plain.made;
            target = plain.target;
            if (plain.name_whole) {
                report->named    = 1;
                report->into     = 1;
                report->name_len = plain.name_len;
                memcpy(report->name, plain.name, sizeof report->name);
            }
        }
        if (code == PICLOCK_OK && holds == PICLOCK_HOLDS_FILE && !head_read(&plain, report))
            code = PICLOCK_E_ARCHIVE;
        if (code == PICLOCK_OK) {
            report->records = 1;
            report->bytes   = plain.bytes;
        }
        /* One file is given back its permission bits and its time before it
         * is given its name. Bytes make a file for its owner alone. */
        if (code == PICLOCK_OK && fd >= 0 && holds == PICLOCK_HOLDS_FILE
            && (fchmod(fd, (mode_t)report->mode) != 0 || file_timed(fd, report, note, note_ctx) != 0)) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        }
        if (code == PICLOCK_OK && fd >= 0 && flushed(fd) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        }
    }
    if (fd >= 0 && close(fd) != 0 && code == PICLOCK_OK) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    /* Damage is in the chunks only once the front has opened. */
    report->in_chunks = opened && in_the_chunks(code);
    if (begun)
        piclock_tree_extract_free(x);
    /* The name is looked for once more, and given. */
    if (code == PICLOCK_OK && target) {
        const char *under = into ? plain.partial : partial;

        if (step(PICLOCK_STEP_PUBLISH) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else if (there(target)) {
            why  = EEXIST;
            code = PICLOCK_E_EXISTS;
            report->at = PICLOCK_AT_TARGET;
        } else if ((is_dir ? rename(under, target) : named_as(under, target)) != 0) {
            why  = errno;
            code = why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else {
            named = 1;
        }
    }
    if (code == PICLOCK_OK && keep) {
        /* Bytes, even none, are handed back as memory that can be given
         * back. */
        if (!plain.kept)
            plain.kept = (uint8_t *)piclock_malloc(1);
        if (!plain.kept) {
            code = PICLOCK_E_MEMORY;
        } else {
            *bytes     = plain.kept;
            *len       = plain.kept_len;
            plain.kept = NULL;
        }
    }
    if (made && !named && is_dir)
        swept(AT_FDCWD, partial, 0);
    else if (made && !named)
        (void)unlink(into ? plain.partial : partial);
    in_closed(&in);
    plain_free(&plain);
    piclock_wipe(ks, sizeof ks);
    if (x)
        piclock_free(x);
    if (partial)
        piclock_free(partial);
    errno = why;
    return code;
}

int piclock_unlock_set(const char *from, const uint8_t *locked, size_t locked_len,
                       const char *to, const piclock_set *offer, const piclock_limits *limits,
                       piclock_tree_note note, void *note_ctx,
                       uint8_t **bytes, size_t *len, piclock_report *report)
{
    return unlocked(from, locked, locked_len, to, 0, offer, limits, note, note_ctx, bytes, len, report);
}

int piclock_unlock_beside(const char *from, const piclock_set *offer, const piclock_limits *limits,
                          piclock_tree_note note, void *note_ctx, piclock_report *report)
{
    return unlocked(from, NULL, 0, NULL, 1, offer, limits, note, note_ctx, NULL, NULL, report);
}

int piclock_kind_of(const char *path)
{
    struct stat st;

    if (!path || lstat(path, &st) != 0 || S_ISDIR(st.st_mode))
        return PICLOCK_HOLDS_DIRECTORY;
    return PICLOCK_HOLDS_FILE;
}

int piclock_inside_file(const char *path, uint8_t **bytes, size_t *len)
{
    struct stat st;
    uint8_t *all;
    size_t want, got = 0;
    int fd, why;

    if (!path || !bytes || !len)
        return PICLOCK_E_ARGUMENT;
    *bytes = NULL;
    *len   = 0;
    fd = plain_opened(path, O_RDONLY, &st);
    if (fd < 0)
        return PICLOCK_E_FILE;
    if (st.st_size < 1 || (uint64_t)st.st_size > PICLOCK_INSIDE_ONE_MAX) {
        close(fd);
        return PICLOCK_E_INSIDE;
    }
    /* One byte more is asked for than the file was long: a file that grew
     * is not the file that was measured. */
    want = (size_t)st.st_size + 1;
    all  = (uint8_t *)piclock_malloc(want);
    if (!all) {
        close(fd);
        return PICLOCK_E_MEMORY;
    }
    if (read_all(fd, all, want, &got) != 0) {
        why = errno;
        close(fd);
        piclock_free(all);
        errno = why;
        return PICLOCK_E_FILE;
    }
    close(fd);
    if (got != want - 1) {
        piclock_free(all);
        return PICLOCK_E_CHANGED;
    }
    *bytes = all;
    *len   = got;
    return PICLOCK_OK;
}

int piclock_rekey_set(const char *file, const piclock_set *old_set, const piclock_limits *limits,
                      const piclock_set *new_set, const uint8_t *const *inside,
                      const piclock_cost *cost, piclock_report *report)
{
    piclock_report none, back;
    piclock_front_info info;
    piclock_picture old_pictures[PICLOCK_PICTURES_MAX], new_pictures[PICLOCK_PICTURES_MAX];
    piclock_set old_made, new_made;
    inside_held held;
    source_in in, again;
    struct stat st;
    uint8_t old_front[PICLOCK_FRONT_MAX], new_front[PICLOCK_FRONT_MAX];
    uint8_t *piece = NULL;
    size_t old_len = 0, new_len = 0, got = 0, i;
    char *partial, *backup, *beside;
    int fd = -1, made_file = 0, named = 0, lost = 0, code = PICLOCK_OK, why = 0;

    if (!report)
        report = &none;
    memset(report, 0, sizeof *report);
    if (!file || !old_set || !new_set || !cost
        || !old_set->pictures || old_set->count < 1 || old_set->count > PICLOCK_PICTURES_MAX
        || (old_set->run && (!old_set->inside || old_set->count != 1 || !old_set->pictures[0].clicks))
        || !new_set->pictures || new_set->count < 1 || new_set->count > PICLOCK_PICTURES_MAX
        || new_set->run || (new_set->inside && !inside))
        return PICLOCK_E_ARGUMENT;
    for (i = 0; new_set->inside && i < new_set->count; i++)
        if (!inside[i])
            return PICLOCK_E_ARGUMENT;
    partial = joined(file, ".partial");
    backup  = joined(file, ".header-backup");
    beside  = directory_of(file);
    if (!partial || !backup || !beside) {
        if (partial)
            piclock_free(partial);
        if (backup)
            piclock_free(backup);
        if (beside)
            piclock_free(beside);
        return PICLOCK_E_MEMORY;
    }
    memset(&held, 0, sizeof held);
    memset(&back, 0, sizeof back);
    memset(&st, 0, sizeof st);
    in.fd    = -1;
    in.bytes = NULL;
    in.len   = 0;
    in.at    = 0;

    /* A header kept beside the file is a rekey in place that did not
     * finish. It is undone as piclock_rekey undoes it, and this one is not
     * made. */
    if (there(backup)) {
        code = rekey_undone(file, backup, beside, limits, report);
        why  = errno;
    }
    if (code == PICLOCK_OK && there(partial)) {
        report->at = PICLOCK_AT_PARTIAL;
        code = PICLOCK_E_EXISTS;
    }
    if (code == PICLOCK_OK) {
        in.fd = plain_opened(file, O_RDONLY, &st);
        if (in.fd < 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_FILE;
        }
    }
    /* The old front, and the new one for the same key and the same chunks. */
    if (code == PICLOCK_OK) {
        code = front_taken(&in, limits, old_front, &old_len, &info, &held);
        why  = errno;
        if (code == PICLOCK_E_FILE)
            report->at = PICLOCK_AT_FILE;
    }
    if (code == PICLOCK_OK) {
        offer_made(old_set, &info, &held, old_pictures, &old_made);
        old_made.holds    = PICLOCK_HOLDS_ANY;
        new_made          = *new_set;
        new_made.pictures = new_pictures;
        new_made.holds    = info.holds;
        for (i = 0; i < new_set->count; i++) {
            new_pictures[i] = new_set->pictures[i];
            if (new_set->inside && code == PICLOCK_OK) {
                code = inside_is(inside[i], new_pictures + i);
                if (code == PICLOCK_OK)
                    piclock_inside_check(inside[i], new_pictures[i].inside, new_pictures[i].inside_check);
            }
        }
        if (code == PICLOCK_OK)
            code = piclock_front_rekey(old_front, old_len, &old_made, limits, &new_made, cost,
                                       new_front, sizeof new_front, &new_len);
        why  = errno;
    }
    inside_free(&held);
    if (code == PICLOCK_OK) {
        piece = (uint8_t *)piclock_malloc(PIECE);
        if (!piece)
            code = PICLOCK_E_MEMORY;
    }
    /* The new file, beside the old: the new front, the new pictures where
     * they go inside, and the chunks as they are. */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_MAKE) == 0)
            fd = open(partial, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0) {
            why  = errno;
            code = why == EEXIST ? PICLOCK_E_EXISTS : PICLOCK_E_FILE;
            report->at = PICLOCK_AT_PARTIAL;
        }
        made_file = fd >= 0;
    }
    if (code == PICLOCK_OK && write_all(fd, new_front, new_len) != 0)
        code = PICLOCK_E_FILE;
    for (i = 0; code == PICLOCK_OK && new_set->inside && i < new_set->count; i++)
        if (write_all(fd, inside[i], new_pictures[i].inside) != 0)
            code = PICLOCK_E_FILE;
    while (code == PICLOCK_OK) {
        if (in_read(&in, piece, PIECE, &got) != 0) {
            lost = 1;
            code = PICLOCK_E_FILE;
        } else if (!got) {
            break;
        } else if (write_all(fd, piece, got) != 0) {
            code = PICLOCK_E_FILE;
        }
    }
    if (code == PICLOCK_E_FILE && made_file && !report->at) {
        why = errno;
        report->at = lost ? PICLOCK_AT_FILE : PICLOCK_AT_PARTIAL;
    }
    /* It is the old file's in what it lets others do, as it is in its name. */
    if (code == PICLOCK_OK
        && (fchmod(fd, st.st_mode & 07777) != 0 || step(PICLOCK_STEP_SYNC) != 0 || flushed(fd) != 0)) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (fd >= 0 && close(fd) != 0 && code == PICLOCK_OK) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    in_closed(&in);
    /* Read whole with the new set before it takes the name. */
    if (code == PICLOCK_OK && step(PICLOCK_STEP_CHECK) != 0) {
        why  = errno;
        code = PICLOCK_E_FILE;
        report->at = PICLOCK_AT_PARTIAL;
    }
    if (code == PICLOCK_OK) {
        if (in_opened(&again, partial, NULL, 0, &back.length) != 0) {
            report->inner = PICLOCK_E_FILE;
        } else {
            report->inner = read_any(&again, &new_made, limits, NULL, NULL, &back, NULL);
            in_closed(&again);
        }
        why = errno;
        if (report->inner != PICLOCK_OK) {
            report->chunk     = back.chunk;
            report->in_chunks = back.in_chunks;
            code = report->inner == PICLOCK_E_MEMORY ? PICLOCK_E_MEMORY : PICLOCK_E_VERIFY;
        }
    }
    /* One step, and the name is the new file's. */
    if (code == PICLOCK_OK) {
        if (step(PICLOCK_STEP_PUBLISH) != 0 || rename(partial, file) != 0) {
            why  = errno;
            code = PICLOCK_E_FILE;
            report->at = PICLOCK_AT_TARGET;
        } else {
            named = 1;
            report->records = back.records;
            report->bytes   = back.bytes;
            report->length  = back.length;
            report->holds   = info.holds;
            memcpy(report->digest, back.digest, sizeof report->digest);
            if (directory_flushed(beside) != 0) {
                why  = errno;
                code = PICLOCK_E_FILE;
                report->at = PICLOCK_AT_TARGET;
            }
        }
    }
    if (made_file && !named)
        (void)unlink(partial);
    if (piece) {
        piclock_wipe(piece, PIECE);
        piclock_free(piece);
    }
    piclock_wipe(old_front, sizeof old_front);
    piclock_wipe(new_front, sizeof new_front);
    piclock_wipe(old_pictures, sizeof old_pictures);
    piclock_wipe(new_pictures, sizeof new_pictures);
    piclock_free(partial);
    piclock_free(backup);
    piclock_free(beside);
    errno = why;
    return code;
}

#else

int piclock_container_supported(void)
{
    return 0;
}

int piclock_lock(const char *directory, const char *to, const piclock_secret *secret,
                 uint32_t radius, uint32_t width, uint32_t height,
                 const piclock_cost *cost, const piclock_limits *limits,
                 const piclock_lock_options *options, piclock_report *report)
{
    (void)directory;
    (void)to;
    (void)secret;
    (void)radius;
    (void)width;
    (void)height;
    (void)cost;
    (void)limits;
    (void)options;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_unlock(const char *from, const char *to, const piclock_secret *secret,
                   uint32_t longer, const piclock_limits *limits,
                   piclock_tree_note note, void *note_ctx, piclock_report *report)
{
    (void)from;
    (void)to;
    (void)secret;
    (void)longer;
    (void)limits;
    (void)note;
    (void)note_ctx;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_verify(const char *from, const piclock_secret *secret, uint32_t longer,
                   const piclock_limits *limits, const piclock_tree_events *events,
                   void *ctx, piclock_report *report)
{
    (void)from;
    (void)secret;
    (void)longer;
    (void)limits;
    (void)events;
    (void)ctx;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_info(const char *from, const piclock_limits *limits,
                 piclock_header_info *info, uint64_t *length)
{
    (void)from;
    (void)limits;
    (void)info;
    (void)length;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_rekey(const char *file, const piclock_secret *old_secret, uint32_t longer,
                  const piclock_limits *limits, const piclock_secret *new_secret,
                  uint32_t radius, uint32_t width, uint32_t height,
                  const piclock_cost *cost, piclock_report *report)
{
    (void)file;
    (void)old_secret;
    (void)longer;
    (void)limits;
    (void)new_secret;
    (void)radius;
    (void)width;
    (void)height;
    (void)cost;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_lock_set(const piclock_what *what, const char *to, const piclock_set *set,
                     const uint8_t *const *inside, const piclock_cost *cost,
                     const piclock_limits *limits, const piclock_lock_options *options,
                     uint8_t **locked, size_t *locked_len, piclock_report *report)
{
    (void)what; (void)to; (void)set; (void)inside; (void)cost; (void)limits; (void)options;
    (void)locked; (void)locked_len;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_unlock_set(const char *from, const uint8_t *locked, size_t locked_len,
                       const char *to, const piclock_set *offer, const piclock_limits *limits,
                       piclock_tree_note note, void *note_ctx,
                       uint8_t **bytes, size_t *len, piclock_report *report)
{
    (void)from; (void)locked; (void)locked_len; (void)to; (void)offer; (void)limits;
    (void)note; (void)note_ctx; (void)bytes; (void)len;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_unlock_beside(const char *from, const piclock_set *offer, const piclock_limits *limits,
                          piclock_tree_note note, void *note_ctx, piclock_report *report)
{
    (void)from; (void)offer; (void)limits; (void)note; (void)note_ctx;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_verify_set(const char *from, const uint8_t *locked, size_t locked_len,
                       const piclock_set *offer, const piclock_limits *limits,
                       const piclock_tree_events *events, void *ctx, piclock_report *report)
{
    (void)from; (void)locked; (void)locked_len; (void)offer; (void)limits; (void)events; (void)ctx;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_info_set(const char *from, const uint8_t *locked, size_t locked_len,
                     const piclock_limits *limits, piclock_front_info *info, uint64_t *length)
{
    (void)from; (void)locked; (void)locked_len; (void)limits; (void)info; (void)length;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_pictures(const char *from, const uint8_t *locked, size_t locked_len,
                     const piclock_limits *limits,
                     uint8_t *bytes[PICLOCK_PICTURES_MAX], size_t len[PICLOCK_PICTURES_MAX],
                     size_t *count)
{
    (void)from; (void)locked; (void)locked_len; (void)limits; (void)bytes; (void)len; (void)count;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_kind_of(const char *path)
{
    (void)path;
    return PICLOCK_HOLDS_DIRECTORY;
}

int piclock_inside_file(const char *path, uint8_t **bytes, size_t *len)
{
    (void)path;
    (void)bytes;
    (void)len;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_rekey_set(const char *file, const piclock_set *old_set, const piclock_limits *limits,
                      const piclock_set *new_set, const uint8_t *const *inside,
                      const piclock_cost *cost, piclock_report *report)
{
    (void)file;
    (void)old_set;
    (void)limits;
    (void)new_set;
    (void)inside;
    (void)cost;
    if (report)
        memset(report, 0, sizeof *report);
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

#endif
