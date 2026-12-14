/* read.h - an MP4 read back: which track is video, how large it is, how
 * many frames it has and where each one lies.
 *
 * A file may come from anywhere. Every length in it is a stranger's, and
 * is held to the file before it is believed. */
#ifndef VIDFRM_READ_H
#define VIDFRM_READ_H

#include "vidfrm/vidfrm.h"
#include "vidfrm/frame.h"

typedef struct {
    uint32_t width, height;         /* as the file says they are shown */
    uint32_t rate_upper, rate_lower;
    uint32_t frames;
    uint32_t rotation;              /* 0, 90, 180 or 270, clockwise, as the file says */
} vidfrm_info;

typedef struct vidfrm_reader vidfrm_reader;

/* The index of the first video track of a file. most is the most pixels
 * of a frame the caller will hold. why, where it is not NULL, is written
 * at every call: the system's own number when the answer is VIDFRM_E_FILE,
 * and 0 otherwise. On a refusal *out is NULL and info holds noughts. */
int  vidfrm_reader_open(vidfrm_reader **out, const char *path, uint64_t most, vidfrm_info *info, int *why);
/* One frame as the file holds it: NAL units, each behind its length. The
 * bytes are the reader's own and are good until the next is asked for. */
int  vidfrm_reader_sample(vidfrm_reader *r, uint32_t number, const uint8_t **bytes, size_t *len, int *why);
void vidfrm_reader_close(vidfrm_reader *r);

/* What a decoder needs of the file: the two parameter sets, and how many
 * bytes the length before a NAL unit has. */
void vidfrm_reader_sets(const vidfrm_reader *r, const uint8_t **sps, size_t *sps_len,
                        const uint8_t **pps, size_t *pps_len, unsigned *length_bytes);
/* Where a frame lies, and how long it is. */
int  vidfrm_reader_place(const vidfrm_reader *r, uint32_t number, uint64_t *place, uint32_t *len);

/* The system calls of reading a file, so that a test can make each fail.
 * Each answers under nought, with the system's number left where the
 * system leaves it, when it fails. NULL puts the system's own back. */
typedef struct {
    int     (*opened)(const char *path);
    /* How long the file is, or under nought where it is not a plain file. */
    int64_t (*length)(int file);
    /* Bytes from a place: how many came, which may be fewer than asked. */
    long    (*got)(int file, uint64_t place, void *to, size_t count);
    int     (*ended)(int file);
} vidfrm_reading;

void vidfrm_set_reading(const vidfrm_reading *calls);

/* ---- for the other readers of a file ----------------------------------------- */

/* A box at the top of a file: where it begins, how long it is with its
 * head, and how long its head is. */
typedef struct {
    uint64_t at, length;
    unsigned head;
    char name[4];
} vidfrm_top;

/* The most boxes looked at before the top of a file is given up on. */
#define VIDFRM_TOP_MOST 1024

/* The box that begins at a place of a file of a length. VIDFRM_E_VIDEO
 * where no whole box is there, VIDFRM_E_FILE where it could not be read. */
int  vidfrm_top_box(int file, uint64_t length, uint64_t place, vidfrm_top *box);
/* All of count bytes from a place, or under nought. */
int  vidfrm_read_all(int file, uint64_t place, void *to, size_t count);
/* A plain file opened through the calls of reading, and its length: under
 * nought, with the system's number left, where it is not one. */
int  vidfrm_read_opened(const char *path, uint64_t *length);
void vidfrm_read_ended(int file);
/* How long the longest frame of a reader's file is, as the file holds it. */
size_t vidfrm_reader_longest(const vidfrm_reader *r);
/* The hold a reader has on its file, and the file's length. */
int  vidfrm_reader_file(const vidfrm_reader *r, uint64_t *length);

/* A file and a decoder together: a video read back. info says the size
 * its frames are shown at, as the stream itself has it. */
typedef struct vidfrm_video vidfrm_video;

int  vidfrm_video_open(vidfrm_video **out, const char *path, uint64_t most, vidfrm_info *info, int *why);
/* The planes of one frame, made here at the size shown: the caller's to
 * free. On a refusal out holds noughts. */
int  vidfrm_video_frame(vidfrm_video *video, uint32_t number, vidfrm_planes *out, int *why);
void vidfrm_video_close(vidfrm_video *video);
/* A unit of a frame's data: unit number `which`, from 0, of the units of
 * user data in frame `number`. id is filled with its 16 bytes, and *bytes
 * is its data, the video's own memory and good until it is asked again.
 * Where there is no such unit the answer is VIDFRM_OK all the same, with
 * *bytes NULL. */
int  vidfrm_video_data(vidfrm_video *video, uint32_t number, unsigned which, uint8_t id[16],
                       const uint8_t **bytes, size_t *len, int *why);
/* The reader of the file under a video. */
vidfrm_reader *vidfrm_video_reader(vidfrm_video *video);

#endif
