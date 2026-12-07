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

/* A file and a decoder together: a video read back. info says the size
 * its frames are shown at, as the stream itself has it. */
typedef struct vidfrm_video vidfrm_video;

int  vidfrm_video_open(vidfrm_video **out, const char *path, uint64_t most, vidfrm_info *info, int *why);
/* The planes of one frame, made here at the size shown: the caller's to
 * free. On a refusal out holds noughts. */
int  vidfrm_video_frame(vidfrm_video *video, uint32_t number, vidfrm_planes *out, int *why);
void vidfrm_video_close(vidfrm_video *video);

#endif
