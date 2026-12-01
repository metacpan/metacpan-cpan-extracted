/* archive.h - a directory and everything in it as one stream of bytes, and
 * the stream as a directory again.
 *
 * There is no cryptography here. A later layer seals the stream and hands it
 * back authenticated. The reader is still written to be handed anything: it
 * is the piece that writes to the owner's disk from bytes it was given.
 *
 * The stream: the eight bytes PICTREE and 1, a record for the root, a record
 * for every entry in tree order (a file's record followed at once by its
 * data), and an end record with a count, a sum and a digest. A record is a
 * type byte, the length of its body in four bytes, and the body. Every number
 * is little-endian.
 *
 *   'D' directory  path length (2), path, mode (4), seconds (8), nanoseconds (4)
 *   'F' file       the same, then size (8). Then size bytes of data
 *   'L' link       path length (2), path, target length (2), target,
 *                  seconds (8), nanoseconds (4)
 *   'E' end        records before it (8), sum of file sizes (8), BLAKE2b in
 *                  32 bytes, personalised "piclock archive", of every byte
 *                  before this record
 *
 * A path is relative, with / between components of 1 to 255 bytes, none of
 * them . or .. and none holding a zero byte, at most 100 of them and 65535
 * bytes in all. The root's path is empty. TREE ORDER is a directory before
 * what is inside it, and the names inside one directory in byte order. Each
 * entry is later in tree order than the one before it, and its parent is a
 * directory already written: so no path comes twice, nothing is inside a
 * file or a link, and a reader need remember one path. */
#ifndef PICLOCK_ARCHIVE_H
#define PICLOCK_ARCHIVE_H

#include <stddef.h>
#include <stdint.h>

#include "piclock/blake2b.h"

#define PICLOCK_TREE_PATH_MAX   65535
#define PICLOCK_TREE_NAME_MAX   255
#define PICLOCK_TREE_DEPTH_MAX  100
#define PICLOCK_TREE_DIGEST     32
#define PICLOCK_TREE_MAGIC      8
/* The longest body there is: a link with the longest path and target. */
#define PICLOCK_TREE_BODY_MAX   (2 + 65535 + 2 + 65535 + 12)

enum {
    PICLOCK_TREE_DIRECTORY = 0x44,
    PICLOCK_TREE_FILE      = 0x46,
    PICLOCK_TREE_LINK      = 0x4C
};

/* One entry. path is not ended with a zero byte. target is, when a reader
 * hands an entry out: the byte after its last is zero and is not counted.
 * mode is the permission bits, 0 to 0777, and is 0 for a link. */
typedef struct {
    int            type;
    const uint8_t *path;
    size_t         path_len;
    const uint8_t *target;
    size_t         target_len;
    uint32_t       mode;
    int64_t        seconds;
    uint32_t       nanoseconds;
    uint64_t       size;
} piclock_tree_entry;

/* Where a stream is written to. Returns PICLOCK_OK, or any other code, which
 * ends the writing and is handed back to whoever called. */
typedef int (*piclock_tree_sink)(void *ctx, const uint8_t *bytes, size_t len);

/* ---- the stream, with no disk in it --------------------------------------- */

/* Writes a stream. begin, then the root, then every entry in tree order with
 * a file's data after it, then end. It will not write a stream a reader
 * would refuse: an entry that breaks a rule above, or data that is not the
 * size its file said, is PICLOCK_E_ARGUMENT and nothing more is written.
 * free releases its memory and may be called at any time, more than once. */
typedef struct {
    piclock_blake2b_state hash;
    piclock_tree_sink     sink;
    void                 *ctx;
    uint8_t              *last;
    size_t                last_len;
    int                   last_type;
    uint64_t              records, bytes, owed;
    int                   stage;
} piclock_tree_writer;

int  piclock_tree_writer_begin(piclock_tree_writer *w, piclock_tree_sink sink, void *ctx);
int  piclock_tree_writer_entry(piclock_tree_writer *w, const piclock_tree_entry *entry);
int  piclock_tree_writer_data(piclock_tree_writer *w, const uint8_t *bytes, size_t len);
int  piclock_tree_writer_end(piclock_tree_writer *w);
void piclock_tree_writer_free(piclock_tree_writer *w);

/* What a reader tells whoever is listening. entry is called for every record
 * but the last, once the record has been checked whole and before anything
 * of a file's data is taken. data is called with a file's bytes as they
 * come, in pieces of any size, and file_done when the last has come (at once
 * for an empty file). Each returns PICLOCK_OK or a code that ends the
 * reading. Any of the three may be NULL. */
typedef struct {
    int (*entry)(void *ctx, const piclock_tree_entry *entry);
    int (*data)(void *ctx, const uint8_t *bytes, size_t len);
    int (*file_done)(void *ctx);
} piclock_tree_events;

/* Reads a stream that is fed to it in pieces of any size. Anything that is
 * not exactly a stream as above is PICLOCK_E_ARCHIVE, from the piece in
 * which it is seen, and nothing fed afterwards is looked at. It holds one
 * record's body and one path, whatever the size of the tree.
 *
 * end says whether the stream was whole: PICLOCK_E_ARCHIVE unless the end
 * record has been read, its count, sum and digest were right, and nothing
 * came after it. free releases its memory and may be called at any time. */
typedef struct {
    piclock_blake2b_state      hash;
    const piclock_tree_events *events;
    void                      *ctx;
    uint8_t                   *body;
    uint8_t                   *last;
    size_t                     last_len;
    int                        last_type;
    uint8_t                    head[PICLOCK_TREE_MAGIC];
    size_t                     have;
    uint32_t                   body_len;
    int                        type;
    int                        stage;
    uint64_t                   records, bytes, owed;
} piclock_tree_parser;

int  piclock_tree_parser_begin(piclock_tree_parser *p, const piclock_tree_events *events, void *ctx);
int  piclock_tree_parser_feed(piclock_tree_parser *p, const uint8_t *bytes, size_t len);
int  piclock_tree_parser_end(piclock_tree_parser *p, uint64_t *records, uint64_t *bytes);
void piclock_tree_parser_free(piclock_tree_parser *p);

/* ---- a tree on a disk ------------------------------------------------------ */

/* What the walk over a directory tells its caller, each with the path it is
 * about (relative, as bytes, not ended with a zero byte) and errno where
 * there was one. The first group is what cannot be kept: any one of them
 * refuses the whole tree. The second is told and refuses nothing. */
enum {
    PICLOCK_NOTE_DEVICE = 1,
    PICLOCK_NOTE_SOCKET,
    PICLOCK_NOTE_PIPE,
    PICLOCK_NOTE_OTHER,
    PICLOCK_NOTE_UNREADABLE,
    PICLOCK_NOTE_NAME,
    PICLOCK_NOTE_DEEP,
    PICLOCK_NOTE_TARGET,
    PICLOCK_NOTE_CHANGED,
    PICLOCK_NOTE_MANY_NAMES = 32,
    PICLOCK_NOTE_LEFT_OUT,
    PICLOCK_NOTE_TIME           /* filling a directory: a time this system's clock cannot hold,
                                   or that the system will not set, was set to the nearest */
};

typedef void (*piclock_tree_note)(void *ctx, int kind, const uint8_t *path, size_t path_len, int why);

/* leave_out is for the file the stream is being written to, when that file
 * is inside the tree: the file with that device and inode is told of and is
 * not kept. */
typedef struct {
    piclock_tree_note note;
    void             *note_ctx;
    int               leave_out;
    uint64_t          leave_device, leave_inode;
} piclock_tree_options;

typedef struct {
    uint64_t records, bytes, refused;
} piclock_tree_totals;

/* 1 where this build can walk a directory and fill one without ever handing
 * the system a path it joined itself, and can give a file back its time to
 * the nanosecond. Elsewhere the functions below answer PICLOCK_E_FILE with
 * errno ENOSYS. */
int piclock_tree_supported(void);

/* The time nearest to seconds that this system's clock holds, which is
 * seconds itself wherever the clock counts in 64 bits. A clock of 32 bits
 * begins in 1901 and ends in 2038. A time past either end is given back as
 * that end, and whoever sets it says so: it is never left as the day the
 * file was made, and never set to what the number becomes when its top half
 * is cut off. */
int64_t piclock_clock_nearest(int64_t seconds);

/* FOR TESTS. 32 has every system answer as one whose clock is 32 bits, and 0
 * as itself. What comes back is how many bits its own clock has. */
int piclock_clock_bits(int pretended);

/* The time of last change for what is open: the one asked for, or, where
 * that is before 1970 and the system sets no such time, the first second of
 * 1970. Some systems set none, and say the time is not one they take. 0 when
 * it has the time asked for. 1 when it has the other, which seconds and
 * nanoseconds then hold, and whoever set it says so, as for a time past the
 * end of a clock. -1 when the system set neither, with errno as the first
 * refusal left it. When the thing was last read is left as it is. */
int piclock_time_give(int fd, int64_t *seconds, uint32_t *nanoseconds);

/* FOR TESTS. 1970 has every system answer as one that sets no time before
 * 1970, and 0 as itself. */
void piclock_clock_begins(int year);

/* Pass one alone: walks the directory, writes nothing, and tells the caller
 * of everything that cannot be kept. PICLOCK_E_TREE when there was any, with
 * totals->refused saying how many. PICLOCK_E_FILE when the root itself cannot
 * be opened as a directory (it is not followed if it is a link). options and
 * totals may be NULL. */
int piclock_tree_check(const char *root, const piclock_tree_options *options,
                       piclock_tree_totals *totals);

/* Both passes: pass one as above, and only if it refused nothing, the
 * stream, written to sink. Neither pass follows a link or leaves the
 * directory. PICLOCK_E_CHANGED when a file was not, at the end of its
 * reading, what it was when it was listed: the caller is told which by a
 * note, and what was written so far is no stream. What refuses nothing is
 * told once, in pass one. */
int piclock_tree_write(const char *root, const piclock_tree_options *options,
                       piclock_tree_sink sink, void *ctx, piclock_tree_totals *totals);

/* Fills a directory from a stream. target is a directory that exists. It is
 * opened once (not followed if it is a link) and every entry is created
 * relative to the open handle of its parent, exclusively and never through a
 * link: so nothing is written outside the target, whatever the stream says.
 *
 * feed takes the stream in pieces of any size. It answers PICLOCK_E_ARCHIVE
 * for a stream that is not one, PICLOCK_E_COLLISION where a name is already
 * there (two names of the stream that are one name on this disk, or a target
 * that was not empty), and PICLOCK_E_FILE with errno where the system
 * failed. After any of them nothing more is created, and what was made is
 * left inside the target for the caller to remove.
 *
 * end says whether the stream was whole, as a reader's end does, and gives
 * the root its mode and time. free closes whatever is open and releases the
 * memory, and may be called at any time.
 *
 * where is the path of the entry that was being made when feed last answered
 * PICLOCK_E_COLLISION or PICLOCK_E_FILE, and stands until the next call. It
 * is NULL after any other answer: a stream that is not one names nothing. */
typedef struct {
    piclock_tree_parser parser;
    int                 fds[PICLOCK_TREE_DEPTH_MAX + 1];
    uint32_t            modes[PICLOCK_TREE_DEPTH_MAX + 1];
    int64_t             seconds[PICLOCK_TREE_DEPTH_MAX + 1];
    uint32_t            nanoseconds[PICLOCK_TREE_DEPTH_MAX + 1];
    int                 depth;
    int                 file;
    uint32_t            file_mode;
    int64_t             file_seconds;
    uint32_t            file_nanoseconds;
    const uint8_t      *where;
    size_t              where_len;
    piclock_tree_note   note;
    void               *note_ctx;
    uint64_t            times;
} piclock_tree_extractor;

int  piclock_tree_extract_begin(piclock_tree_extractor *x, const char *target);

/* After begin: note is told, as PICLOCK_NOTE_TIME with its path, of every
 * entry whose time this system's clock cannot hold, or that the system
 * would not set, and which was given the nearest. times counts them whether
 * or not anyone is told. */
void piclock_tree_extract_tell(piclock_tree_extractor *x, piclock_tree_note note, void *ctx);
int  piclock_tree_extract_feed(piclock_tree_extractor *x, const uint8_t *bytes, size_t len);
int  piclock_tree_extract_end(piclock_tree_extractor *x, uint64_t *records, uint64_t *bytes);
void piclock_tree_extract_free(piclock_tree_extractor *x);

/* For tests: called in pass two with an entry's path at three moments, so
 * that a test can change the tree under the walk at each of them. LISTED is
 * when the entry has been found in its directory and before it is opened.
 * OPENED is when a file has been opened and found to be the one that was
 * listed, and READ is when its last byte has been read and before it is
 * looked at again. NULL takes the hook away. */
enum {
    PICLOCK_TREE_LISTED = 0,
    PICLOCK_TREE_OPENED,
    PICLOCK_TREE_READ
};

void piclock_tree_set_hook(void (*hook)(const uint8_t *path, size_t path_len, int stage));

#endif
