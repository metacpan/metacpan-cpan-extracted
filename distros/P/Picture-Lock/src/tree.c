#include "piclock/config.h"
#include "piclock/piclock.h"
#include "piclock/archive.h"
#include "piclock/wipe.h"

#include <errno.h>
#include <string.h>
#include <time.h>

/* A tree on a disk: the walk that turns a directory into a stream, and the
 * filling of a directory from one. Neither ever hands the system a path it
 * joined together itself. Every name is taken relative to the open handle
 * of the directory it is in, and no link is followed. */

static void (*tree_hook)(const uint8_t *path, size_t path_len, int stage) = NULL;

void piclock_tree_set_hook(void (*hook)(const uint8_t *path, size_t path_len, int stage))
{
    tree_hook = hook;
}

/* ---- the clock ------------------------------------------------------------ */

static int clock_pretended = 0;
static int clock_begins_pretended = 0;

int piclock_clock_bits(int pretended)
{
    clock_pretended = pretended == 32 ? 32 : 0;
    return (int)(sizeof(time_t) * 8);
}

void piclock_clock_begins(int year)
{
    clock_begins_pretended = year == 1970 ? 1970 : 0;
}

int64_t piclock_clock_nearest(int64_t seconds)
{
    int64_t least, most;

    if (clock_pretended == 32) {
        least = -INT64_C(2147483648);
        most  = INT64_C(2147483647);
#if defined(_WIN32)
    } else if (sizeof(time_t) >= 8) {
        /* A file's time there counts from the first day of 1601, in tenths
         * of a microsecond that fill 63 bits in the year 30828. */
        least = -INT64_C(11644473600);
        most  = INT64_C(910692730085);
#else
    } else if (sizeof(time_t) >= 8) {
        return seconds;
#endif
    } else if ((time_t)-1 < 0) {
        least = -INT64_C(2147483648);
        most  = INT64_C(2147483647);
    } else {
        least = 0;
        most  = INT64_C(4294967295);
    }
    return seconds < least ? least : seconds > most ? most : seconds;
}

/* Both or neither: a system that can walk a directory by its handles but
 * cannot set a time to the nanosecond would give back a tree with every
 * time wrong, and say nothing. */
#if defined(_WIN32) || (defined(PICLOCK_HAVE_OPENAT) && defined(PICLOCK_HAVE_UTIMENSAT))

/* On Windows every call below that is the system's is windows.h's, which
 * has each as that system has it. A name is joined there to the path of a
 * directory that is held open so that nobody can put another in its place,
 * which is what a handle is for here. Two things in this file know: a name
 * that Windows cannot hold is refused before the system is asked, and the
 * links are looked at again when a directory has been filled. */
#if defined(_WIN32)
#include "piclock/portable.h"
#define PICLOCK_WINDOWS_AS_POSIX 1
#include "piclock/windows.h"
#else
#include <sys/types.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
#endif

#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif

#define CHUNK 65536

#if defined(PICLOCK_HAVE_ST_MTIM)
#define NANOSECONDS(st) ((st).st_mtim.tv_nsec)
#elif defined(PICLOCK_HAVE_ST_MTIMESPEC)
#define NANOSECONDS(st) ((st).st_mtimespec.tv_nsec)
#elif defined(PICLOCK_HAVE_ST_MTIMENSEC)
#define NANOSECONDS(st) ((st).st_mtimensec)
#else
#define NANOSECONDS(st) 0
#endif

int piclock_tree_supported(void)
{
    return 1;
}

/* ---- the walk ------------------------------------------------------------- */

typedef struct {
    const piclock_tree_options *options;
    piclock_tree_writer        *out;
    piclock_tree_totals         totals;
    uint8_t                    *path;
    uint8_t                    *buffer;
    char                       *target;
    int                         code;
    int                         why;
} walk;

typedef struct {
    const char *name;
    size_t      len;
} listed;

/* Told to the caller, and counted when it is something that cannot be kept.
 * In pass two such a thing was not there in pass one: the writing stops. */
static void note(walk *w, int kind, size_t path_len, int why)
{
    if (kind < PICLOCK_NOTE_MANY_NAMES) {
        w->totals.refused++;
        if (w->out && w->code == PICLOCK_OK)
            w->code = kind == PICLOCK_NOTE_CHANGED ? PICLOCK_E_CHANGED : PICLOCK_E_TREE;
    }
    if (w->options && w->options->note)
        w->options->note(w->options->note_ctx, kind, w->path, path_len, why);
}

static uint32_t nanoseconds_of(const struct stat *st)
{
    long n = (long)NANOSECONDS(*st);

    return n < 0 || n > 999999999 ? 0 : (uint32_t)n;
}

static int same_time(const struct stat *a, const struct stat *b)
{
    return a->st_mtime == b->st_mtime && nanoseconds_of(a) == nanoseconds_of(b);
}

static int by_bytes(const void *a, const void *b)
{
    const listed *x = (const listed *)a, *y = (const listed *)b;
    int order = memcmp(x->name, y->name, x->len < y->len ? x->len : y->len);

    if (order)
        return order;
    return x->len < y->len ? -1 : x->len > y->len;
}

/* The names in a directory, in byte order. They are read whole before any
 * is acted on, since the order a system gives them in is its own. */
static int names_of(DIR *dir, char **blob_out, size_t *used_out, listed **list_out, size_t *count_out)
{
    char *blob = NULL, *grown;
    listed *list = NULL;
    size_t used = 0, room = 0, count = 0, i, at, len;
    struct dirent *entry;

    for (;;) {
        errno = 0;
        entry = readdir(dir);
        if (!entry)
            break;
        len = strlen(entry->d_name);
        if ((len == 1 && entry->d_name[0] == '.')
            || (len == 2 && entry->d_name[0] == '.' && entry->d_name[1] == '.'))
            continue;
        if (used + len + 1 > room) {
            room  = (used + len + 1) * 2 + 1024;
            grown = (char *)piclock_realloc(blob, room);
            if (!grown) {
                errno = ENOMEM;
                break;
            }
            blob = grown;
        }
        memcpy(blob + used, entry->d_name, len + 1);
        used += len + 1;
        count++;
    }
    if (errno) {
        if (blob) {
            piclock_wipe(blob, used);
            piclock_free(blob);
        }
        return -1;
    }
    if (count) {
        list = (listed *)piclock_malloc(count * sizeof *list);
        if (!list) {
            piclock_wipe(blob, used);
            piclock_free(blob);
            errno = ENOMEM;
            return -1;
        }
        for (i = 0, at = 0; i < count; i++) {
            list[i].name = blob + at;
            list[i].len  = strlen(blob + at);
            at += list[i].len + 1;
        }
        qsort(list, count, sizeof *list, by_bytes);
    }
    *blob_out  = blob;
    *used_out  = used;
    *list_out  = list;
    *count_out = count;
    return 0;
}

static void entry_from(piclock_tree_entry *e, int type, const walk *w, size_t path_len,
                       const struct stat *st)
{
    memset(e, 0, sizeof *e);
    e->type        = type;
    e->path        = w->path;
    e->path_len    = path_len;
    e->mode        = type == PICLOCK_TREE_LINK ? 0 : (uint32_t)(st->st_mode & 0777);
    e->seconds     = (int64_t)st->st_mtime;
    e->nanoseconds = nanoseconds_of(st);
    e->size        = type == PICLOCK_TREE_FILE ? (uint64_t)st->st_size : 0;
}

/* The writer's own refusal here would mean the walk made a path the format
 * does not take, which the checks before it are there to prevent. Whatever
 * the sink answers is passed on. */
static void written(walk *w, int code)
{
    if (code != PICLOCK_OK && w->code == PICLOCK_OK)
        w->code = code;
}

static void walk_directory(walk *w, DIR *dir, size_t path_len, size_t depth);

static void walk_into(walk *w, int parent, const char *name, size_t path_len, size_t depth)
{
    piclock_tree_entry e;
    struct stat st;
    DIR *dir;
    int fd, why;

    fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) {
        note(w, PICLOCK_NOTE_UNREADABLE, path_len, errno);
        return;
    }
    if (fstat(fd, &st) != 0 || !S_ISDIR(st.st_mode) || !(dir = fdopendir(fd))) {
        why = errno;
        close(fd);
        note(w, PICLOCK_NOTE_UNREADABLE, path_len, why);
        return;
    }
    w->totals.records++;
    if (w->out) {
        entry_from(&e, PICLOCK_TREE_DIRECTORY, w, path_len, &st);
        written(w, piclock_tree_writer_entry(w->out, &e));
    }
    if (w->code == PICLOCK_OK)
        walk_directory(w, dir, path_len, depth);
    closedir(dir);
}

/* A file in pass two: what is opened must be the file that was listed, and
 * when its last byte has been read it must have the size and the time it was
 * listed with. Whatever was new at its opening is still new then, so its
 * size and time are looked at once, at the end. */
static void file_written(walk *w, int fd, const struct stat *was, size_t path_len)
{
    piclock_tree_entry e;
    struct stat now;
    uint64_t left;
    ssize_t got;
    size_t want;

    if (fstat(fd, &now) != 0 || !S_ISREG(now.st_mode)
        || now.st_dev != was->st_dev || now.st_ino != was->st_ino) {
        note(w, PICLOCK_NOTE_CHANGED, path_len, 0);
        return;
    }
    if (tree_hook)
        tree_hook(w->path, path_len, PICLOCK_TREE_OPENED);
    entry_from(&e, PICLOCK_TREE_FILE, w, path_len, &now);
    written(w, piclock_tree_writer_entry(w->out, &e));
    left = e.size;
    while (w->code == PICLOCK_OK && left) {
        want = left < CHUNK ? (size_t)left : CHUNK;
        got  = read(fd, w->buffer, want);
        if (got < 0 && errno == EINTR)
            continue;
        if (got < 0) {
            w->why = errno;
            note(w, PICLOCK_NOTE_UNREADABLE, path_len, w->why);
            w->code = PICLOCK_E_FILE;
            return;
        }
        if (got == 0) {
            note(w, PICLOCK_NOTE_CHANGED, path_len, 0);
            return;
        }
        written(w, piclock_tree_writer_data(w->out, w->buffer, (size_t)got));
        left -= (uint64_t)got;
    }
    if (w->code != PICLOCK_OK)
        return;
    /* A byte more than its size means it grew while it was read. */
    do {
        got = read(fd, w->buffer, 1);
    } while (got < 0 && errno == EINTR);
    if (tree_hook)
        tree_hook(w->path, path_len, PICLOCK_TREE_READ);
    if (got != 0 || fstat(fd, &now) != 0 || now.st_size != was->st_size || !same_time(&now, was))
        note(w, PICLOCK_NOTE_CHANGED, path_len, 0);
}

static void walk_file(walk *w, int parent, const char *name, const struct stat *st, size_t path_len)
{
    int fd;

    /* Not to wait, should a pipe have taken the file's place since it was
     * listed. A plain file is read the same either way. */
    fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) {
        note(w, PICLOCK_NOTE_UNREADABLE, path_len, errno);
        return;
    }
    w->totals.records++;
    w->totals.bytes += (uint64_t)st->st_size;
    if (w->out) {
        file_written(w, fd, st, path_len);
    } else if (st->st_nlink > 1) {
        note(w, PICLOCK_NOTE_MANY_NAMES, path_len, 0);
    }
    close(fd);
}

static void walk_link(walk *w, int parent, const char *name, const struct stat *st, size_t path_len)
{
    piclock_tree_entry e;
    ssize_t got = readlinkat(parent, name, w->target, PICLOCK_TREE_PATH_MAX + 1);

    if (got < 0) {
        note(w, PICLOCK_NOTE_UNREADABLE, path_len, errno);
        return;
    }
    if (got < 1 || got > PICLOCK_TREE_PATH_MAX || memchr(w->target, 0, (size_t)got)) {
        note(w, PICLOCK_NOTE_TARGET, path_len, 0);
        return;
    }
    w->totals.records++;
    if (w->out) {
        entry_from(&e, PICLOCK_TREE_LINK, w, path_len, st);
        e.target     = (const uint8_t *)w->target;
        e.target_len = (size_t)got;
        written(w, piclock_tree_writer_entry(w->out, &e));
    }
}

static int kind_of(mode_t mode)
{
    if (S_ISCHR(mode) || S_ISBLK(mode))
        return PICLOCK_NOTE_DEVICE;
    if (S_ISSOCK(mode))
        return PICLOCK_NOTE_SOCKET;
    if (S_ISFIFO(mode))
        return PICLOCK_NOTE_PIPE;
    return PICLOCK_NOTE_OTHER;
}

/* Everything in one directory, in byte order of its names. path holds the
 * directory's own path, path_len bytes of it, and each name is written
 * after it in turn. */
static void walk_directory(walk *w, DIR *dir, size_t path_len, size_t depth)
{
    char *blob = NULL;
    listed *list = NULL;
    size_t count = 0, i, len, used = 0;
    struct stat st;
    int here = dirfd(dir);

    if (names_of(dir, &blob, &used, &list, &count) != 0) {
        /* No memory for its names is no fault of the directory's. */
        if (errno == ENOMEM)
            written(w, PICLOCK_E_MEMORY);
        else
            note(w, PICLOCK_NOTE_UNREADABLE, path_len, errno);
        return;
    }
    for (i = 0; i < count && w->code == PICLOCK_OK; i++) {
        len = path_len ? path_len + 1 + list[i].len : list[i].len;
        /* A name or a path longer than the format takes is told of by the
         * directory it is in, since it has no path of its own to give. */
        if (list[i].len > PICLOCK_TREE_NAME_MAX || len > PICLOCK_TREE_PATH_MAX) {
            note(w, PICLOCK_NOTE_NAME, path_len, ENAMETOOLONG);
            continue;
        }
        if (path_len)
            w->path[path_len] = '/';
        memcpy(w->path + (path_len ? path_len + 1 : 0), list[i].name, list[i].len);
        if (depth + 1 > PICLOCK_TREE_DEPTH_MAX) {
            note(w, PICLOCK_NOTE_DEEP, len, 0);
            continue;
        }
        if (fstatat(here, list[i].name, &st, AT_SYMLINK_NOFOLLOW) != 0) {
            note(w, PICLOCK_NOTE_UNREADABLE, len, errno);
            continue;
        }
        if (w->out && tree_hook)
            tree_hook(w->path, len, PICLOCK_TREE_LISTED);
        if (w->options && w->options->leave_out
            && (uint64_t)st.st_dev == w->options->leave_device
            && (uint64_t)st.st_ino == w->options->leave_inode) {
            if (!w->out)
                note(w, PICLOCK_NOTE_LEFT_OUT, len, 0);
            continue;
        }
        if (S_ISDIR(st.st_mode))
            walk_into(w, here, list[i].name, len, depth + 1);
        else if (S_ISREG(st.st_mode))
            walk_file(w, here, list[i].name, &st, len);
        else if (S_ISLNK(st.st_mode))
            walk_link(w, here, list[i].name, &st, len);
        else
            note(w, kind_of(st.st_mode), len, 0);
    }
    if (list)
        piclock_free(list);
    if (blob) {
        piclock_wipe(blob, used);
        piclock_free(blob);
    }
}

static int walk_tree(const char *root, const piclock_tree_options *options,
                     piclock_tree_writer *out, piclock_tree_totals *totals)
{
    piclock_tree_entry e;
    struct stat st;
    walk w;
    DIR *dir;
    int fd, why;

    if (!root)
        return PICLOCK_E_ARGUMENT;
    memset(&w, 0, sizeof w);
    w.options = options;
    w.out     = out;
    fd = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0)
        return PICLOCK_E_FILE;
    if (fstat(fd, &st) != 0 || !S_ISDIR(st.st_mode) || !(dir = fdopendir(fd))) {
        why = errno;
        close(fd);
        errno = why;
        return PICLOCK_E_FILE;
    }
    w.path   = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX + 1);
    w.buffer = (uint8_t *)piclock_malloc(CHUNK);
    w.target = (char *)piclock_malloc(PICLOCK_TREE_PATH_MAX + 1);
    if (!w.path || !w.buffer || !w.target) {
        w.code = PICLOCK_E_MEMORY;
    } else {
        w.totals.records = 1;
        if (out) {
            entry_from(&e, PICLOCK_TREE_DIRECTORY, &w, 0, &st);
            written(&w, piclock_tree_writer_entry(out, &e));
        }
        if (w.code == PICLOCK_OK)
            walk_directory(&w, dir, 0, 0);
    }
    why = w.why ? w.why : errno;
    closedir(dir);
    if (w.path) {
        piclock_wipe(w.path, PICLOCK_TREE_PATH_MAX + 1);
        piclock_free(w.path);
    }
    if (w.buffer) {
        piclock_wipe(w.buffer, CHUNK);
        piclock_free(w.buffer);
    }
    if (w.target) {
        piclock_wipe(w.target, PICLOCK_TREE_PATH_MAX + 1);
        piclock_free(w.target);
    }
    errno = why;
    if (totals)
        *totals = w.totals;
    if (w.code != PICLOCK_OK)
        return w.code;
    return w.totals.refused ? PICLOCK_E_TREE : PICLOCK_OK;
}

int piclock_tree_check(const char *root, const piclock_tree_options *options,
                       piclock_tree_totals *totals)
{
    return walk_tree(root, options, NULL, totals);
}

int piclock_tree_write(const char *root, const piclock_tree_options *options,
                       piclock_tree_sink sink, void *ctx, piclock_tree_totals *totals)
{
    piclock_tree_writer out;
    int code, why;

    if (!sink)
        return PICLOCK_E_ARGUMENT;
    code = walk_tree(root, options, NULL, totals);
    if (code != PICLOCK_OK)
        return code;
    code = piclock_tree_writer_begin(&out, sink, ctx);
    if (code == PICLOCK_OK)
        code = walk_tree(root, options, &out, totals);
    if (code == PICLOCK_OK)
        code = piclock_tree_writer_end(&out);
    why = errno;
    piclock_tree_writer_free(&out);
    errno = why;
    return code;
}

/* ---- filling a directory --------------------------------------------------- */

/* A time for a handle or for a name. Only the modification time is set: the
 * time of last reading is left as the system has it. The seconds are ones
 * this system's clock holds: time_kept saw to that. A system may still set
 * no time before 1970 and say the time is not one it takes, and one that is
 * taken to be such a system says the same. */
static int time_set(int fd, int parent, const char *name, int64_t seconds, uint32_t nanoseconds)
{
    struct timespec times[2];

    if (clock_begins_pretended && seconds < 0) {
        errno = EINVAL;
        return -1;
    }
    times[0].tv_sec  = 0;
    times[0].tv_nsec = UTIME_OMIT;
    times[1].tv_sec  = (time_t)seconds;
    times[1].tv_nsec = (long)nanoseconds;
    if (name)
        return utimensat(parent, name, times, AT_SYMLINK_NOFOLLOW);
    return futimens(fd, times);
}

int piclock_time_give(int fd, int64_t *seconds, uint32_t *nanoseconds)
{
    int why;

    if (time_set(fd, -1, NULL, *seconds, *nanoseconds) == 0)
        return 0;
    if (*seconds >= 0)
        return -1;
    why = errno;
    if (time_set(fd, -1, NULL, 0, 0) != 0) {
        errno = why;
        return -1;
    }
    *seconds     = 0;
    *nanoseconds = 0;
    return 1;
}

/* The time an entry is given: its own, or the nearest this system's clock
 * holds, which is then counted and told with the entry's path. */
static int64_t time_kept(piclock_tree_extractor *x, const piclock_tree_entry *e, uint32_t *nanoseconds)
{
    int64_t nearest = piclock_clock_nearest(e->seconds);

    *nanoseconds = e->nanoseconds;
    if (nearest != e->seconds) {
        *nanoseconds = 0;
        x->times++;
        if (x->note)
            x->note(x->note_ctx, PICLOCK_NOTE_TIME, e->path, e->path_len, 0);
    }
    return nearest;
}

/* A thing gets its time last: a directory when the last thing in it has
 * been made, a file when its last byte has. Its path is at hand only when
 * it is first made, so a time before 1970 is asked of the system then. One
 * the system will not set becomes the first second of 1970, which is the
 * time the thing gets at the last, and is counted and told as time_kept
 * does: once for a thing, whichever of the two found it. */
static int time_asked(piclock_tree_extractor *x, const piclock_tree_entry *e, int fd,
                      int64_t *seconds, uint32_t *nanoseconds)
{
    int told = *seconds != e->seconds, given;

    if (*seconds >= 0)
        return PICLOCK_OK;
    given = piclock_time_give(fd, seconds, nanoseconds);
    if (given < 0)
        return PICLOCK_E_FILE;
    if (given > 0 && !told) {
        x->times++;
        if (x->note)
            x->note(x->note_ctx, PICLOCK_NOTE_TIME, e->path, e->path_len, 0);
    }
    return PICLOCK_OK;
}

/* The system refused. A name that is already there is two names of the
 * stream being one name on this disk. A name the disk will not take as text
 * is one this system cannot hold: a Mac says so of a name that is not
 * UTF-8, and Windows has no way to write one. Anything else is the system's
 * own failure, with errno left as it set it. */
static int failed(void)
{
    if (errno == EEXIST)
        return PICLOCK_E_COLLISION;
#ifdef EILSEQ
    if (errno == EILSEQ)
        return PICLOCK_E_NAME;
#endif
    return PICLOCK_E_FILE;
}

/* Whether what the system said of a link it would not make is that none may
 * be made here, and not that this one could not be. */
static int link_refused(void)
{
    if (errno == EPERM)
        return 1;
#ifdef ENOTSUP
    if (errno == ENOTSUP)
        return 1;
#endif
#ifdef EOPNOTSUPP
    if (errno == EOPNOTSUPP)
        return 1;
#endif
    return 0;
}

/* The deepest directory that is open has had its last entry: it gets its
 * mode and its time, and is closed. */
static int level_close(piclock_tree_extractor *x)
{
    int fd = x->fds[x->depth], why;
    int code = PICLOCK_OK;

    if (fchmod(fd, (mode_t)x->modes[x->depth]) != 0
        || time_set(fd, -1, NULL, x->seconds[x->depth], x->nanoseconds[x->depth]) != 0)
        code = PICLOCK_E_FILE;
    why = errno;
    close(fd);
    errno = why;
    x->fds[x->depth] = -1;
    x->depth--;
    return code;
}

static int on_entry(void *ctx, const piclock_tree_entry *e)
{
    piclock_tree_extractor *x = (piclock_tree_extractor *)ctx;
    char name[PICLOCK_TREE_NAME_MAX + 1];
    size_t i, start = 0;
    int64_t seconds;
    uint32_t nanoseconds;
    int parts = 1, fd, parent, why;

    x->where     = e->path;
    x->where_len = e->path_len;
    if (!e->path_len) {
        x->modes[0]   = e->mode;
        x->seconds[0] = time_kept(x, e, &x->nanoseconds[0]);
        return time_asked(x, e, x->fds[0], &x->seconds[0], &x->nanoseconds[0]);
    }
    for (i = 0; i < e->path_len; i++)
        if (e->path[i] == '/') {
            parts++;
            start = i + 1;
        }
    /* The order of the stream means its parent is open, at this depth or
     * above it. Everything deeper has had its last entry. */
    while (x->depth > parts - 1)
        if (level_close(x) != PICLOCK_OK)
            return PICLOCK_E_FILE;
    if (x->depth != parts - 1)
        return PICLOCK_E_ARCHIVE;
    memcpy(name, e->path + start, e->path_len - start);
    name[e->path_len - start] = '\0';
    parent = x->fds[x->depth];
#if defined(_WIN32)
    /* Asked of the system, such a name would become another name or none:
     * one that ends in a dot loses the dot, and NUL is no file at all. */
    if (piclock_name_windows((const uint8_t *)name, e->path_len - start))
        return PICLOCK_E_NAME;
#endif

    switch (e->type) {
    case PICLOCK_TREE_DIRECTORY:
        if (mkdirat(parent, name, 0700) != 0)
            return failed();
        fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (fd < 0)
            return PICLOCK_E_FILE;
        x->depth++;
        x->fds[x->depth]     = fd;
        x->modes[x->depth]   = e->mode;
        x->seconds[x->depth] = time_kept(x, e, &x->nanoseconds[x->depth]);
        return time_asked(x, e, fd, &x->seconds[x->depth], &x->nanoseconds[x->depth]);

    case PICLOCK_TREE_FILE:
        fd = openat(parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0)
            return failed();
        x->file         = fd;
        x->file_mode    = e->mode;
        x->file_seconds = time_kept(x, e, &x->file_nanoseconds);
        return time_asked(x, e, fd, &x->file_seconds, &x->file_nanoseconds);

    default:
        /* Where a link may not be made the system says it is not permitted:
         * Windows of whoever lacks the right, and any system of a disk that
         * has no links. */
        if (symlinkat((const char *)e->target, parent, name) != 0)
            return link_refused() ? PICLOCK_E_LINK : failed();
        /* Not every system can set the time of a link itself. */
        seconds = time_kept(x, e, &nanoseconds);
        why = errno;
        (void)time_set(-1, parent, name, seconds, nanoseconds);
        errno = why;
        return PICLOCK_OK;
    }
}

static int on_data(void *ctx, const uint8_t *bytes, size_t len)
{
    piclock_tree_extractor *x = (piclock_tree_extractor *)ctx;
    ssize_t put;

    while (len) {
        put = write(x->file, bytes, len);
        if (put < 0 && errno == EINTR)
            continue;
        if (put < 0)
            return PICLOCK_E_FILE;
        bytes += put;
        len   -= (size_t)put;
    }
    return PICLOCK_OK;
}

static int on_file_done(void *ctx)
{
    piclock_tree_extractor *x = (piclock_tree_extractor *)ctx;
    int fd = x->file, code = PICLOCK_OK, why;

    x->file = -1;
    if (fchmod(fd, (mode_t)x->file_mode) != 0
        || time_set(fd, -1, NULL, x->file_seconds, x->file_nanoseconds) != 0) {
        why = errno;
        close(fd);
        errno = why;
        return PICLOCK_E_FILE;
    }
    if (close(fd) != 0)
        code = PICLOCK_E_FILE;
    return code;
}

static const piclock_tree_events extract_events = { on_entry, on_data, on_file_done };

int piclock_tree_extract_begin(piclock_tree_extractor *x, const char *target)
{
    int code, why;

    if (!x || !target)
        return PICLOCK_E_ARGUMENT;
    memset(x, 0, sizeof *x);
    x->depth = -1;
    x->file  = -1;
    code = piclock_tree_parser_begin(&x->parser, &extract_events, x);
    if (code != PICLOCK_OK)
        return code;
    x->fds[0] = open(target, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (x->fds[0] < 0) {
        why = errno;
        piclock_tree_parser_free(&x->parser);
        errno = why;
        return PICLOCK_E_FILE;
    }
    x->depth = 0;
    return PICLOCK_OK;
}

void piclock_tree_extract_tell(piclock_tree_extractor *x, piclock_tree_note note, void *ctx)
{
    if (!x)
        return;
    x->note     = note;
    x->note_ctx = ctx;
}

int piclock_tree_extract_feed(piclock_tree_extractor *x, const uint8_t *bytes, size_t len)
{
    int code;

    if (!x || x->depth < 0)
        return PICLOCK_E_ARGUMENT;
    code = piclock_tree_parser_feed(&x->parser, bytes, len);
    /* Only what could not be made is about one entry. */
    if (code != PICLOCK_E_COLLISION && code != PICLOCK_E_FILE && code != PICLOCK_E_NAME && code != PICLOCK_E_LINK) {
        x->where     = NULL;
        x->where_len = 0;
    }
    return code;
}

int piclock_tree_extract_end(piclock_tree_extractor *x, uint64_t *records, uint64_t *bytes)
{
    int code;

    if (!x || x->depth < 0)
        return PICLOCK_E_ARGUMENT;
    code = piclock_tree_parser_end(&x->parser, records, bytes);
    x->where     = NULL;
    x->where_len = 0;
#if defined(_WIN32)
    /* Everything a link could point at is there now. */
    piclock_w_links_settled(x->fds[0], code == PICLOCK_OK);
#endif
    while (code == PICLOCK_OK && x->depth >= 0)
        code = level_close(x);
    return code;
}

void piclock_tree_extract_free(piclock_tree_extractor *x)
{
    int why = errno;

    if (!x)
        return;
#if defined(_WIN32)
    if (x->depth >= 0)
        piclock_w_links_settled(x->fds[0], 0);
#endif
    if (x->file >= 0)
        close(x->file);
    for (; x->depth >= 0; x->depth--)
        if (x->fds[x->depth] >= 0)
            close(x->fds[x->depth]);
    x->file = -1;
    piclock_tree_parser_free(&x->parser);
    x->where     = NULL;
    x->where_len = 0;
    errno = why;
}

#else

int piclock_tree_supported(void)
{
    return 0;
}

int piclock_tree_check(const char *root, const piclock_tree_options *options,
                       piclock_tree_totals *totals)
{
    (void)root;
    (void)options;
    (void)totals;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_tree_write(const char *root, const piclock_tree_options *options,
                       piclock_tree_sink sink, void *ctx, piclock_tree_totals *totals)
{
    (void)root;
    (void)options;
    (void)sink;
    (void)ctx;
    (void)totals;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_tree_extract_begin(piclock_tree_extractor *x, const char *target)
{
    (void)x;
    (void)target;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

void piclock_tree_extract_tell(piclock_tree_extractor *x, piclock_tree_note note, void *ctx)
{
    (void)x;
    (void)note;
    (void)ctx;
}

int piclock_time_give(int fd, int64_t *seconds, uint32_t *nanoseconds)
{
    (void)fd;
    (void)seconds;
    (void)nanoseconds;
    errno = ENOSYS;
    return -1;
}

int piclock_tree_extract_feed(piclock_tree_extractor *x, const uint8_t *bytes, size_t len)
{
    (void)x;
    (void)bytes;
    (void)len;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

int piclock_tree_extract_end(piclock_tree_extractor *x, uint64_t *records, uint64_t *bytes)
{
    (void)x;
    (void)records;
    (void)bytes;
    errno = ENOSYS;
    return PICLOCK_E_FILE;
}

void piclock_tree_extract_free(piclock_tree_extractor *x)
{
    (void)x;
}

#endif
