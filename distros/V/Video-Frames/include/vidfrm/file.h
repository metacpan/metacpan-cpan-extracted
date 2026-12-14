/* file.h - the MP4 a video is written into: its index first and its frames
 * after, a frame at a time, in memory that is fixed when it is begun. */
#ifndef VIDFRM_FILE_H
#define VIDFRM_FILE_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/stream.h"
#include "vidfrm/meta.h"

/* What a file was when it was ended. */
typedef struct {
    uint64_t bytes;     /* the length of the file */
    uint32_t frames;
    uint32_t level;     /* ten times the level it says: 32 is level 3.2 */
} vidfrm_written;

typedef struct vidfrm_file vidfrm_file;

/* A file is written beside its path, as PATH.writing, and takes the path's
 * place when it is whole. why, where it is not NULL, is written at every
 * call: the system's own number when the answer is VIDFRM_E_WRITE, and 0
 * otherwise.
 *
 * begin writes everything before the first frame, with noughts where a
 * number is not yet known. frame adds one frame, a NAL unit. end fills in
 * the numbers, makes sure of the file and renames it. It frees the file
 * whatever it answers. Where anything stops the writing the new file is
 * removed, and every call after it but end and abandon is refused. A file
 * ended before the count it was begun with, and a frame offered past it,
 * are refused in the same way. */
int  vidfrm_file_begin(vidfrm_file **out, const char *path, const vidfrm_how *how, int *why);
/* The same, for a file that holds the metadata of a list of items. The
 * list is held and ordered here, written before the first frame, and not
 * kept: every byte of it is in the file when this returns. A list that is
 * not held, and one whose bytes pass VIDFRM_BEFORE_MOST, are the caller's
 * mistake and no file is begun. With no items it is vidfrm_file_begin. */
int  vidfrm_file_begin_with(vidfrm_file **out, const char *path, const vidfrm_how *how,
                            const vidfrm_item *items, size_t count, int *why);
/* The bytes a held list adds to a file of these settings. */
uint64_t vidfrm_file_added(const vidfrm_how *how, const vidfrm_item *const *ordered, size_t count);
int  vidfrm_file_frame(vidfrm_file *file, const uint8_t *nal, size_t len, int *why);
/* The same, with a unit that lies before the frame's own in its sample:
 * the frame's length in the index is that of both. A first unit of no
 * bytes is no unit. */
int  vidfrm_file_frame_with(vidfrm_file *file, const uint8_t *first, size_t first_len, const uint8_t *nal, size_t len, int *why);
/* Stops the writing for a mistake of the caller's: the new file is removed,
 * as where a frame is offered past the count. */
int  vidfrm_file_stop(vidfrm_file *file, int *why);
int  vidfrm_file_end(vidfrm_file *file, vidfrm_written *about, int *why);
void vidfrm_file_abandon(vidfrm_file *file);
/* How many frames it has taken. */
uint32_t vidfrm_file_frames(const vidfrm_file *file);

/* The system calls of writing a file, so that a test can make a disk fail
 * at each of them. Each answers under nought, with the system's number
 * left where the system leaves it, when it fails. NULL puts the system's
 * own back. */
typedef struct {
    int  (*begun)(const char *path);        /* a new file, refused where one is */
    long (*put)(int file, const void *bytes, size_t count);
    int  (*sought)(int file, uint32_t place);
    int  (*sure)(int file);
    int  (*ended)(int file);
    int  (*named)(const char *from, const char *to);
    int  (*gone)(const char *path);
} vidfrm_filing;

void vidfrm_set_filing(const vidfrm_filing *calls);

/* ---- for the other writer of a file ---------------------------------------------- */

/* The longest ending a new file's name is given: ".writing.99". */
#define VIDFRM_ENDING_ROOM 12
/* A new file begun beside a path, as PATH.writing, or PATH.writing.1 to
 * .99 where that name is taken: its handle, with the name it was given in
 * `writing`, which has room for the path and VIDFRM_ENDING_ROOM more and a
 * nought. Under nought, with the system's number left, where none could
 * be begun. */
int  vidfrm_file_beside(const char *path, char *writing);
/* All of count bytes written, or under nought. */
int  vidfrm_file_put(int handle, const void *bytes, size_t count);
/* The calls of writing a file, as they now are. */
const vidfrm_filing *vidfrm_filing_now(void);

/* A file is under 4 GiB, and its offsets are 32 bits. */
#define VIDFRM_FILE_MOST UINT64_C(0xFFFFFFFF)

#endif
